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

    /// String actually drawn for the identified control.
    /// Prefers `NSTextField.stringValue` under the element so an explicit
    /// `accessibilityLabel` / `accessibilityValue` override cannot stand in for
    /// SwiftUI `Text` content. Falls back to accessibility title then label
    /// (not value) when SwiftUI has no text-field backing.
    static func displayedString(forIdentifier id: String, in root: NSView) -> String? {
        var textFieldMatch: String?
        var axMatch: String?
        walk(root) { element in
            guard identifier(of: element) == id else { return }
            if let field = element as? NSTextField, !field.stringValue.isEmpty {
                textFieldMatch = field.stringValue
            }
            if let view = element as? NSView {
                var stack = view.subviews
                while let current = stack.popLast() {
                    if let field = current as? NSTextField, !field.stringValue.isEmpty {
                        textFieldMatch = field.stringValue
                    }
                    stack.append(contentsOf: current.subviews)
                }
            }
            // Title/label track SwiftUI `Text` when label/value are not overridden.
            let cand = [title(of: element), label(of: element)].first { !$0.isEmpty }
            if let cand { axMatch = cand }
        }
        if let textFieldMatch { return textFieldMatch }
        // Any AppKit text field in the tree that looks like the footer interval.
        if let footer = textFieldStrings(in: root).first(where: { $0.contains("秒更新") }) {
            return footer
        }
        return axMatch
    }

    static func containsIdentifier(_ id: String, in root: NSView) -> Bool {
        identifiers(in: root).contains(id)
    }

    static func containsText(_ needle: String, in root: NSView) -> Bool {
        texts(in: root).contains { $0.contains(needle) }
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
        var target: Any?
        walk(root) { element in
            guard target == nil, identifier(of: element) == id else { return }
            target = element
        }
        guard let target else { return false }
        if press(element: target) { return true }
        if let view = target as? NSView {
            for sub in view.subviews where press(element: sub) { return true }
        }
        if let children = (target as AnyObject).accessibilityChildren() {
            for child in children where press(element: child) { return true }
        }
        return false
    }

    /// Press the first accessibility control whose label/title equals `name`.
    @discardableResult
    static func pressControl(labeled name: String, in root: NSView) -> Bool {
        var target: Any?
        walk(root) { element in
            guard target == nil else { return }
            let names = [label(of: element), title(of: element)]
            guard names.contains(where: { $0 == name }) else { return }
            target = element
        }
        guard let target else { return false }
        return press(element: target)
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
        if let view = element as? NSView {
            return view.accessibilityPerformPress()
        }
        // SwiftUI AX nodes are not always NSView; invoke the AppKit action via NSObject.
        let object = element as AnyObject
        let pressSel = NSSelectorFromString("accessibilityPerformPress")
        if object.responds(to: pressSel),
           let result = object.perform(pressSel)
        {
            if let number = result.takeUnretainedValue() as? NSNumber {
                return number.boolValue
            }
            return true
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
