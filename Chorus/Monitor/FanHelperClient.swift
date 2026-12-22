import ChorusCore
import Foundation
import ServiceManagement

enum FanHelperRegistration: Sendable, Equatable {
    case notRegistered
    case enabled
    case requiresApproval
    case notFound
    case unknown
    case unavailable

    var isEnabled: Bool { self == .enabled }
}

/// Connection to the independent fan helper. Tests supply a fake.
protocol FanHelperConnecting: AnyObject, Sendable {
    func registrationStatus() async -> FanHelperRegistration
    /// Called only from the user's「允許輔助程序…」action.
    func register() async -> FanHelperRegistration
    func status() async -> FanHelperStatus?
    func setCooling(level: Int, ticket: String, hotCelsius: Int) async -> (FanHelperStatus?, String?)
    func disconnect()
    var connectionCount: Int { get }
    var registrationCount: Int { get }
}

/// Production client. Never registers unless `register()` is called by the allow button.
final class FanHelperClient: FanHelperConnecting, @unchecked Sendable {
    private let lock = NSLock()
    private var connection: NSXPCConnection?
    private var connections = 0
    private var registrations = 0
    private let testHost: Bool
    private let plistName: String
    private let isRelease: Bool

    init(
        plistName: String = {
            #if DEBUG
            FanHelperConstants.daemonPlistName(forRelease: false)
            #else
            FanHelperConstants.daemonPlistName(forRelease: true)
            #endif
        }(),
        isRelease: Bool = {
            #if DEBUG
            false
            #else
            true
            #endif
        }(),
        testHost: Bool = {
            // PERF1-R6: no runtime XCTest switches in Release.
            #if DEBUG
            ProcessInfo.processInfo.environment["XCTestConfigurationFilePath"] != nil
            #else
            false
            #endif
        }()
    ) {
        self.plistName = plistName
        self.isRelease = isRelease
        self.testHost = testHost
    }

    var connectionCount: Int {
        lock.lock(); defer { lock.unlock() }
        return connections
    }

    var registrationCount: Int {
        lock.lock(); defer { lock.unlock() }
        return registrations
    }

    func registrationStatus() async -> FanHelperRegistration {
        if testHost { return .unavailable }
        return map(SMAppService.daemon(plistName: plistName).status)
    }

    func register() async -> FanHelperRegistration {
        countRegistration()
        if testHost { return .unavailable }
        let daemon = SMAppService.daemon(plistName: plistName)
        do {
            try daemon.register()
        } catch {
            if daemon.status == .requiresApproval {
                return .requiresApproval
            }
        }
        return map(daemon.status)
    }

    func status() async -> FanHelperStatus? {
        guard let proxy = remoteProxy() else { return nil }
        return await withCheckedContinuation { continuation in
            let once = FanHelperReplyGate()
            let finish: @Sendable (Data?) -> Void = { data in
                guard once.claim() else { return }
                continuation.resume(returning: data.flatMap(FanHelperStatus.decode))
            }
            guard let helper = proxy.proxy as? ChorusFanHelperXPC else {
                finish(nil)
                return
            }
            helper.status { data in finish(data) }
            DispatchQueue.global().asyncAfter(deadline: .now() + 5) { finish(nil) }
        }
    }

    func setCooling(level: Int, ticket: String, hotCelsius: Int) async -> (FanHelperStatus?, String?) {
        guard let proxy = remoteProxy() else { return (nil, FanHelperError.unavailable.rawValue) }
        return await withCheckedContinuation { continuation in
            let once = FanHelperReplyGate()
            let finish: @Sendable (Data?, String?) -> Void = { data, error in
                guard once.claim() else { return }
                continuation.resume(returning: (data.flatMap(FanHelperStatus.decode), error))
            }
            guard let helper = proxy.proxy as? ChorusFanHelperXPC else {
                finish(nil, FanHelperError.unavailable.rawValue)
                return
            }
            helper.setCooling(level, ticket: ticket, hotCelsius: hotCelsius) { data, error in
                finish(data, error)
            }
            DispatchQueue.global().asyncAfter(deadline: .now() + 5) {
                finish(nil, FanHelperError.unavailable.rawValue)
            }
        }
    }

    private func countRegistration() {
        lock.lock()
        registrations += 1
        lock.unlock()
    }

    func disconnect() {
        lock.lock()
        let current = connection
        connection = nil
        lock.unlock()
        current?.invalidate()
    }

    private struct ProxyBox: @unchecked Sendable {
        let proxy: Any
    }

    private func remoteProxy() -> ProxyBox? {
        if testHost { return nil }
        lock.lock()
        defer { lock.unlock() }
        if connection == nil {
            let created = NSXPCConnection(
                machServiceName: FanHelperConstants.machServiceName(forRelease: isRelease),
                options: .privileged
            )
            created.remoteObjectInterface = NSXPCInterface(with: ChorusFanHelperXPC.self)
            created.setCodeSigningRequirement(FanHelperConstants.helperRequirement(forRelease: isRelease))
            created.invalidationHandler = { [weak self] in
                guard let self else { return }
                self.lock.lock()
                self.connection = nil
                self.lock.unlock()
            }
            created.resume()
            connection = created
            connections += 1
        }
        guard let connection else { return nil }
        let proxy = connection.remoteObjectProxyWithErrorHandler { _ in }
        return ProxyBox(proxy: proxy)
    }

    private func map(_ status: SMAppService.Status) -> FanHelperRegistration {
        switch status {
        case .notRegistered: .notRegistered
        case .enabled: .enabled
        case .requiresApproval: .requiresApproval
        case .notFound: .notFound
        @unknown default: .unknown
        }
    }
}

private final class FanHelperReplyGate: @unchecked Sendable {
    private let lock = NSLock()
    private var used = false

    func claim() -> Bool {
        lock.lock()
        defer { lock.unlock() }
        if used { return false }
        used = true
        return true
    }
}
