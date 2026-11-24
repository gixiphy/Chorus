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

    static func containsIdentifier(_ id: String, in root: NSView) -> Bool {
        identifiers(in: root).contains(id)
    }

    static func containsText(_ needle: String, in root: NSView) -> Bool {
        texts(in: root).contains { $0.contains(needle) }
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
