import Darwin
import Foundation
import ObjectiveC

protocol TouchBarFrameworkLoading {
    func open(path: String) -> UnsafeMutableRawPointer?
    func contains(symbol: String, handle: UnsafeMutableRawPointer) -> Bool
    func close(handle: UnsafeMutableRawPointer)
}

protocol TouchBarSelectorInspecting {
    func typeEncoding(className: String, selectorName: String) -> String?
}

/// Seam that would invoke private present/dismiss entry points.
/// Production never calls through this until ABI is verified; fakes count attempts.
@MainActor
protocol TouchBarPrivateInvoking: AnyObject {
    /// Incremented immediately before any private present/dismiss call.
    var invocationAttempts: Int { get }
    func presentSystemModal(
        touchBar: AnyObject,
        placement: Int64,
        systemTrayItemIdentifier: String?
    )
    func dismissSystemModal(touchBar: AnyObject)
}

enum TouchBarPresentationOutcome: Equatable, Sendable {
    case presented
    case dismissed
    case refused(reason: String)
    case alreadyIdle
}

/// Injected present/dismiss route. Production AppState passes `nil` until TB-3.
struct TouchBarABIRoute: Equatable, Sendable {
    /// macOS major version this route was verified against (TB-R).
    var macOSMajorVersion: Int
}

/// Production invoker stub. Never reached while `abiVerified` is false; present refuses first.
@MainActor
final class DisabledTouchBarPrivateInvoker: TouchBarPrivateInvoking {
    private(set) var invocationAttempts = 0

    func presentSystemModal(
        touchBar: AnyObject,
        placement: Int64,
        systemTrayItemIdentifier: String?
    ) {
        invocationAttempts += 1
    }

    func dismissSystemModal(touchBar: AnyObject) {
        invocationAttempts += 1
    }
}

struct DLTouchBarFrameworkLoader: TouchBarFrameworkLoading {
    func open(path: String) -> UnsafeMutableRawPointer? {
        dlopen(path, RTLD_LAZY | RTLD_LOCAL)
    }

    func contains(symbol: String, handle: UnsafeMutableRawPointer) -> Bool {
        dlsym(handle, symbol) != nil
    }

    func close(handle: UnsafeMutableRawPointer) {
        dlclose(handle)
    }
}

struct ObjCTouchBarSelectorInspector: TouchBarSelectorInspecting {
    func typeEncoding(className: String, selectorName: String) -> String? {
        guard let cls = NSClassFromString(className) else { return nil }
        let selector = NSSelectorFromString(selectorName)
        guard let method = class_getClassMethod(cls, selector) else { return nil }
        guard let encoding = method_getTypeEncoding(method) else { return nil }
        return String(cString: encoding)
    }
}

/// Owns a dlopen handle and guarantees a single close, including from `deinit`.
private final class TouchBarOpenedHandle: @unchecked Sendable {
    private let handle: UnsafeMutableRawPointer
    private let closeFn: (UnsafeMutableRawPointer) -> Void
    private let lock = NSLock()
    private var closed = false

    init(handle: UnsafeMutableRawPointer, closeFn: @escaping (UnsafeMutableRawPointer) -> Void) {
        self.handle = handle
        self.closeFn = closeFn
    }

    var rawHandle: UnsafeMutableRawPointer { handle }

    func closeOnce() {
        lock.lock()
        defer { lock.unlock() }
        guard !closed else { return }
        closed = true
        closeFn(handle)
    }

    deinit {
        closeOnce()
    }
}

@MainActor
final class TouchBarPrivateBridge: TouchBarRuntimeInspecting {
    static let frameworkPath =
        "/System/Library/PrivateFrameworks/DFRFoundation.framework/DFRFoundation"

    /// Hard gate: no pinned ABI declaration for target macOS; production must not call.
    static let abiVerified = false
    static let presentationDisabledReason =
        "abiUnverified: no pinned private present/dismiss ABI for this macOS; presentation disabled"

    /// Instance route injected at init. Default `nil` keeps production presentation refused.
    private let abiRoute: TouchBarABIRoute?

    /// True only when a non-nil route was injected (tests / future TB-3).
    var isPresentationRouteAvailable: Bool { abiRoute != nil }

    private enum Candidate {
        case selector(className: String, name: String, required: Bool)
        case cSymbol(name: String, required: Bool)
    }

    private static let candidates: [Candidate] = [
        .selector(
            className: "NSTouchBar",
            name: "presentSystemModalTouchBar:placement:systemTrayItemIdentifier:",
            required: true
        ),
        .selector(
            className: "NSTouchBar",
            name: "dismissSystemModalTouchBar:",
            required: true
        ),
        .selector(
            className: "NSTouchBar",
            name: "presentSystemModalFunctionBar:placement:systemTrayItemIdentifier:",
            required: false
        ),
        .selector(
            className: "NSTouchBar",
            name: "minimizeSystemModalTouchBar:",
            required: false
        ),
        .selector(
            className: "NSTouchBarItem",
            name: "addSystemTrayItem:",
            required: false
        ),
        .selector(
            className: "NSTouchBarItem",
            name: "removeSystemTrayItem:",
            required: false
        ),
        .cSymbol(name: "DFRElementSetControlStripPresenceForIdentifier", required: false),
        .cSymbol(name: "DFRSystemModalShowsCloseBoxWhenFrontMost", required: false),
        .cSymbol(name: "_DFRGetServerPID", required: false),
    ]

    private enum LoadState {
        case notAttempted
        case opened
        case failed
        case shutDown
    }

    private let loader: any TouchBarFrameworkLoading
    private let selectors: any TouchBarSelectorInspecting
    private let invoker: any TouchBarPrivateInvoking
    private var loadState: LoadState = .notAttempted
    /// Nonisolated so `deinit` can release without hopping to the main actor.
    nonisolated(unsafe) private var openedHandle: TouchBarOpenedHandle?
    private(set) var isPresenting = false
    private var presentedTouchBar: AnyObject?

    var invocationAttempts: Int { invoker.invocationAttempts }

    init(
        loader: any TouchBarFrameworkLoading = DLTouchBarFrameworkLoader(),
        selectors: any TouchBarSelectorInspecting = ObjCTouchBarSelectorInspector(),
        invoker: any TouchBarPrivateInvoking = DisabledTouchBarPrivateInvoker(),
        abiRoute: TouchBarABIRoute? = nil
    ) {
        self.loader = loader
        self.selectors = selectors
        self.invoker = invoker
        self.abiRoute = abiRoute
    }

    deinit {
        openedHandle?.closeOnce()
        openedHandle = nil
    }

    func frameworkState() -> TouchBarProbeState {
        switch ensureLoaded() {
        case .opened:
            return .present
        case .failed:
            return .missing
        case .shutDown, .notAttempted:
            return .unknown
        }
    }

    func inspectSymbols() -> [TouchBarSymbolObservation] {
        let state = ensureLoaded()
        if case .shutDown = state {
            return Self.unknownObservations()
        }

        let handle = openedHandle?.rawHandle

        return Self.candidates.map { candidate in
            switch candidate {
            case .selector(let className, let name, let required):
                let encoding = selectors.typeEncoding(className: className, selectorName: name)
                return TouchBarSymbolObservation(
                    name: name,
                    required: required,
                    state: encoding == nil ? .missing : .present,
                    typeEncoding: encoding
                )
            case .cSymbol(let name, let required):
                guard let handle else {
                    return TouchBarSymbolObservation(
                        name: name,
                        required: required,
                        state: .unknown,
                        typeEncoding: nil
                    )
                }
                let present = loader.contains(symbol: name, handle: handle)
                return TouchBarSymbolObservation(
                    name: name,
                    required: required,
                    state: present ? .present : .missing,
                    typeEncoding: nil
                )
            }
        }
    }

    /// Present only when an injected route is available and required metadata is present.
    /// Without a route, always refuses and never invokes private entry points.
    @discardableResult
    func present(
        touchBar: AnyObject,
        placement: Int64 = 0,
        systemTrayItemIdentifier: String? = nil
    ) -> TouchBarPresentationOutcome {
        guard abiRoute != nil else {
            return .refused(reason: Self.presentationDisabledReason)
        }
        let symbols = inspectSymbols()
        let requiredOK = symbols.filter(\.required).allSatisfy { $0.state == .present }
        guard requiredOK, frameworkState() == .present else {
            return .refused(reason: "requiredCapabilitiesMissing")
        }
        invoker.presentSystemModal(
            touchBar: touchBar,
            placement: placement,
            systemTrayItemIdentifier: systemTrayItemIdentifier
        )
        isPresenting = true
        presentedTouchBar = touchBar
        return .presented
    }

    /// Dismiss only our own presentation. Idempotent when idle.
    /// When no route is injected, clears local ownership without private dismiss.
    @discardableResult
    func dismiss() -> TouchBarPresentationOutcome {
        guard isPresenting else {
            return .alreadyIdle
        }
        if abiRoute != nil, let touchBar = presentedTouchBar {
            invoker.dismissSystemModal(touchBar: touchBar)
            isPresenting = false
            presentedTouchBar = nil
            return .dismissed
        }
        isPresenting = false
        presentedTouchBar = nil
        return .refused(reason: Self.presentationDisabledReason)
    }

    func shutdown() {
        if isPresenting {
            _ = dismiss()
        }
        isPresenting = false
        presentedTouchBar = nil
        switch loadState {
        case .opened:
            openedHandle?.closeOnce()
            openedHandle = nil
            loadState = .shutDown
        case .failed, .notAttempted:
            loadState = .shutDown
        case .shutDown:
            break
        }
    }

    @discardableResult
    private func ensureLoaded() -> LoadState {
        switch loadState {
        case .notAttempted:
            if let handle = loader.open(path: Self.frameworkPath) {
                let loader = self.loader
                openedHandle = TouchBarOpenedHandle(handle: handle) { loader.close(handle: $0) }
                loadState = .opened
            } else {
                loadState = .failed
            }
            return loadState
        case .opened, .failed, .shutDown:
            return loadState
        }
    }

    private static func unknownObservations() -> [TouchBarSymbolObservation] {
        candidates.map { candidate in
            switch candidate {
            case .selector(_, let name, let required), .cSymbol(let name, let required):
                return TouchBarSymbolObservation(
                    name: name,
                    required: required,
                    state: .unknown,
                    typeEncoding: nil
                )
            }
        }
    }
}
