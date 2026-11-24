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
    private var loadState: LoadState = .notAttempted
    /// Nonisolated so `deinit` can release without hopping to the main actor.
    nonisolated(unsafe) private var openedHandle: TouchBarOpenedHandle?

    init(
        loader: any TouchBarFrameworkLoading = DLTouchBarFrameworkLoader(),
        selectors: any TouchBarSelectorInspecting = ObjCTouchBarSelectorInspector()
    ) {
        self.loader = loader
        self.selectors = selectors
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

    func shutdown() {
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
