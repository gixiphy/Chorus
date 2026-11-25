import AppKit
import Foundation
import SwiftUI

/// Walks the AppKit / SwiftUI accessibility tree of a hosted view.
/// Effect tests use this so removing a rendered control fails — reading View
/// inputs or source strings alone is not enough.
@MainActor
enum AccessibilityRenderProbe {
    /// Host `view` in an off-screen window so SwiftUI materializes accessibility nodes.
    @discardableResult
    static func attachToWindow<V: View>(_ hosting: NSHostingView<V>, size: CGSize) -> NSWindow {
        hosting.frame = NSRect(origin: .zero, size: size)
        let window = NSWindow(
            contentRect: NSRect(origin: .zero, size: size),
            styleMask: [.borderless],
            backing: .buffered,
            defer: false
        )
        window.isReleasedWhenClosed = false
        window.alphaValue = 0
        window.contentView = hosting
        window.orderFrontRegardless()
        hosting.layoutSubtreeIfNeeded()
        return window
    }

    static func identifiers(in root: NSView) -> Set<String> {
        var found = Set<String>()
        walk(root) { element in
            let id = identifier(of: element)
            if !id.isEmpty { found.insert(id) }
        }
        return found
    }

    static func texts(in root: NSView) -> [String] {
        var found: [String] = []
        walk(root) { element in
            for text in [label(of: element), title(of: element), value(of: element)] where !text.isEmpty {
                found.append(text)
            }
        }
        return found
    }

    static func value(forIdentifier id: String, in root: NSView) -> String? {
        var match: String?
        walk(root) { element in
            guard identifier(of: element) == id else { return }
            let cand = [value(of: element), label(of: element), title(of: element)]
                .first { !$0.isEmpty }
            if let cand { match = cand }
        }
        return match
    }

    /// `stringValue` of an `NSTextField` that **itself** has accessibility
    /// identifier `id`. Returns a value only when exactly one such field
    /// exists; zero or duplicate identifiers yield `nil` so a later impostor
    /// cannot overwrite the formal footer's text. Does not read child fields,
    /// other text fields, AX title/label, or any tree-wide string match.
    static func textFieldStringValue(forIdentifier id: String, in root: NSView) -> String? {
        textField(forIdentifier: id, in: root)?.stringValue
    }

    /// Type into the unique editable `NSTextField` with accessibility identifier `id`
    /// and notify its control so SwiftUI Bindings update.
    @discardableResult
    static func typeIntoTextField(
        identifier id: String,
        value: String,
        in root: NSView
    ) -> Bool {
        var matches: [NSTextField] = []
        walk(root) { element in
            guard let field = element as? NSTextField else { return }
            guard identifier(of: field) == id else { return }
            matches.append(field)
        }
        guard matches.count == 1, let field = matches.first else { return false }
        field.window?.makeFirstResponder(field)
        field.stringValue = value
        let notification = Notification(
            name: NSControl.textDidChangeNotification,
            object: field
        )
        NotificationCenter.default.post(notification)
        field.delegate?.controlTextDidChange?(notification)
        if let action = field.action, let target = field.target {
            _ = target.perform(action, with: field)
        }
        field.sendAction(field.action, to: field.target)
        return true
    }

    /// The unique formal `NSTextField` with accessibility identifier `id`, or
    /// `nil` when zero / duplicate matches. Exposes drawn visibility fields so
    /// a clear / hidden impostor cannot satisfy string-only checks.
    static func textField(
        forIdentifier id: String,
        in root: NSView
    ) -> (stringValue: String, textColor: NSColor?, isHidden: Bool)? {
        var matches: [NSTextField] = []
        walk(root) { element in
            guard let field = element as? NSTextField else { return }
            guard identifier(of: field) == id else { return }
            matches.append(field)
        }
        guard matches.count == 1, let field = matches.first else { return nil }
        return (field.stringValue, field.textColor, field.isHidden)
    }

    /// Drawn text for the identified control: only the matching `NSTextField`'s
    /// own `stringValue` (same rules as `textFieldStringValue`).
    static func displayedString(forIdentifier id: String, in root: NSView) -> String? {
        textFieldStringValue(forIdentifier: id, in: root)
    }

    static func containsIdentifier(_ id: String, in root: NSView) -> Bool {
        identifiers(in: root).contains(id)
    }

    static func containsText(_ needle: String, in root: NSView) -> Bool {
        texts(in: root).contains { $0.contains(needle) }
    }

    /// `NSControl.isEnabled` of the first control with accessibility identifier `id`.
    /// Returns `nil` when no such control exists. SwiftUI `.disabled` must flip this.
    static func isControlEnabled(forIdentifier id: String, in root: NSView) -> Bool? {
        var match: Bool?
        walk(root) { element in
            guard match == nil, identifier(of: element) == id else { return }
            if let control = element as? NSControl {
                match = control.isEnabled
                return
            }
            let object = element as AnyObject
            let sel = NSSelectorFromString("isAccessibilityEnabled")
            if object.responds(to: sel),
               let unmanaged = object.perform(sel),
               let number = unmanaged.takeUnretainedValue() as? NSNumber
            {
                match = number.boolValue
            }
        }
        return match
    }

    /// Frame of the first `NSView` with accessibility identifier `id`, in `root` coordinates.
    static func frame(forIdentifier id: String, in root: NSView) -> CGRect? {
        var match: CGRect?
        walk(root) { element in
            guard match == nil, identifier(of: element) == id else { return }
            guard let view = element as? NSView else { return }
            match = view.convert(view.bounds, to: root)
        }
        return match
    }

    static func textFieldStrings(in root: NSView) -> [String] {
        var found: [String] = []
        walk(root) { element in
            if let field = element as? NSTextField {
                let value = field.stringValue
                if !value.isEmpty { found.append(value) }
            }
        }
        return found
    }

    /// Press the first control with the given accessibility identifier.
    @discardableResult
    static func pressControl(identifier id: String, in root: NSView) -> Bool {
        var button: NSButton?
        var control: NSControl?
        var fallback: Any?
        walk(root) { element in
            guard identifier(of: element) == id else { return }
            if button == nil, let match = element as? NSButton { button = match }
            if control == nil, let match = element as? NSControl { control = match }
            if fallback == nil { fallback = element }
        }
        if let button {
            button.performClick(nil)
            return true
        }
        if let control {
            control.performClick(nil)
            return true
        }
        guard let target = fallback else { return false }
        if press(element: target) { return true }
        if let view = target as? NSView {
            for sub in view.subviews where press(element: sub) { return true }
        }
        if let children = (target as AnyObject).accessibilityChildren() {
            for child in children where press(element: child) { return true }
        }
        return false
    }

    /// Deliver a keyDown to the formal key-catcher (or first responder) in `root`.
    @discardableResult
    static func sendKeyDown(keyCode: UInt16, in root: NSView) -> Bool {
        var catcher: NSView?
        walk(root) { element in
            guard catcher == nil,
                  let view = element as? NSView,
                  identifier(of: view) == "menubar-calendar-key-catcher"
            else { return }
            catcher = view
        }
        let target = catcher ?? root
        guard let window = target.window ?? root.window else { return false }
        window.makeFirstResponder(target)
        guard let event = NSEvent.keyEvent(
            with: .keyDown,
            location: .zero,
            modifierFlags: [],
            timestamp: ProcessInfo.processInfo.systemUptime,
            windowNumber: window.windowNumber,
            context: nil,
            characters: "",
            charactersIgnoringModifiers: "",
            isARepeat: false,
            keyCode: keyCode
        ) else { return false }
        target.keyDown(with: event)
        return true
    }

    /// Press the accessibility element with identifier `id` via `accessibilityPerformPress()`.
    @discardableResult
    static func press(identifier id: String, in root: NSView) -> Bool {
        var target: Any?
        walk(root) { element in
            guard target == nil, identifier(of: element) == id else { return }
            target = element
        }
        guard let target else { return false }
        if let button = target as? NSButton {
            button.performClick(nil)
            return true
        }
        if let control = target as? NSControl {
            control.performClick(nil)
            return true
        }
        return press(element: target)
    }

    /// Press the first accessibility control whose label/title equals `name`.
    @discardableResult
    static func pressControl(labeled name: String, in root: NSView) -> Bool {
        var button: NSButton?
        var fallback: Any?
        walk(root) { element in
            let names = [label(of: element), title(of: element)]
            guard names.contains(where: { $0 == name }) else { return }
            if button == nil, let match = element as? NSButton { button = match }
            if fallback == nil { fallback = element }
        }
        if let button {
            button.performClick(nil)
            return true
        }
        guard let target = fallback else { return false }
        return press(element: target)
    }

    /// Click the first `NSButton` whose title/label contains `needle`.
    @discardableResult
    static func pressButton(titleContaining needle: String, in root: NSView) -> Bool {
        var clicked = false
        walk(root) { element in
            guard !clicked else { return }
            let titles: [String]
            if let button = element as? NSButton {
                titles = [button.title, button.alternateTitle, label(of: button), title(of: button)]
            } else {
                let names = [label(of: element), title(of: element)]
                guard names.contains(where: { $0.contains(needle) }) else { return }
                if press(element: element) { clicked = true }
                return
            }
            guard titles.contains(where: { $0.contains(needle) }) else { return }
            if let button = element as? NSButton {
                button.performClick(nil)
                clicked = true
            }
        }
        return clicked
    }

    @discardableResult
    private static func press(element: Any) -> Bool {
        if let button = element as? NSButton {
            button.performClick(nil)
            return true
        }
        if let control = element as? NSControl {
            control.performClick(nil)
            return true
        }
        if let view = element as? NSView, view.accessibilityPerformPress() {
            return true
        }
        // SwiftUI AX nodes are not always NSView; invoke the AppKit action via NSObject.
        let object = element as AnyObject
        let pressSel = NSSelectorFromString("accessibilityPerformPress")
        if object.responds(to: pressSel),
           let result = object.perform(pressSel),
           let number = result.takeUnretainedValue() as? NSNumber
        {
            return number.boolValue
        }
        let actionSel = NSSelectorFromString("accessibilityPerformAction:")
        if object.responds(to: actionSel) {
            _ = object.perform(actionSel, with: "AXPress")
            return true
        }
        return false
    }

    private static func walk(_ root: Any, visit: (Any) -> Void) {
        var stack: [Any] = [root]
        var seen = Set<UInt>()
        while let current = stack.popLast() {
            let token = UInt(bitPattern: ObjectIdentifier(current as AnyObject))
            if seen.contains(token) { continue }
            seen.insert(token)
            visit(current)
            if let view = current as? NSView {
                stack.append(contentsOf: view.subviews)
            }
            if let children = (current as AnyObject).accessibilityChildren() {
                stack.append(contentsOf: children)
            }
        }
    }

    private static func identifier(of element: Any) -> String {
        if let view = element as? NSView {
            return view.accessibilityIdentifier()
        }
        return axString(element, selector: "accessibilityIdentifier")
    }

    private static func label(of element: Any) -> String {
        if let view = element as? NSView {
            return view.accessibilityLabel() ?? ""
        }
        return axString(element, selector: "accessibilityLabel")
    }

    private static func title(of element: Any) -> String {
        if let view = element as? NSView {
            return view.accessibilityTitle() ?? ""
        }
        return axString(element, selector: "accessibilityTitle")
    }

    private static func value(of element: Any) -> String {
        if let view = element as? NSView {
            if let string = view.accessibilityValue() as? String { return string }
            if let number = view.accessibilityValue() as? NSNumber { return number.stringValue }
            return ""
        }
        return axString(element, selector: "accessibilityValue")
    }

    /// Avoid NSAccessibilityProtocol optional/non-optional String mismatches across SDKs.
    private static func axString(_ element: Any, selector name: String) -> String {
        let object = element as AnyObject
        let sel = Selector(name)
        guard object.responds(to: sel) else { return "" }
        guard let unmanaged = object.perform(sel) else { return "" }
        let value = unmanaged.takeUnretainedValue()
        if let string = value as? String { return string }
        if let number = value as? NSNumber { return number.stringValue }
        return ""
    }
}
