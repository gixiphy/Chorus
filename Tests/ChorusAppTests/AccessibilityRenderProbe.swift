import AppKit
import Foundation
import SwiftUI
@testable import Chorus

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

    /// The unique `NSTextField` with accessibility identifier `id`, or nil.
    static func nsTextField(forIdentifier id: String, in root: NSView) -> NSTextField? {
        var matches: [NSTextField] = []
        walk(root) { element in
            guard let field = element as? NSTextField else { return }
            guard identifier(of: field) == id else { return }
            matches.append(field)
        }
        guard matches.count == 1 else { return nil }
        return matches.first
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
        if let editor = field.currentEditor() as? NSText {
            let range = NSRange(location: 0, length: (editor.string as NSString).length)
            editor.replaceCharacters(in: range, with: value)
        }
        field.stringValue = value
        let change = Notification(
            name: NSControl.textDidChangeNotification,
            object: field
        )
        NotificationCenter.default.post(change)
        field.delegate?.controlTextDidChange?(change)
        let end = Notification(
            name: NSControl.textDidEndEditingNotification,
            object: field
        )
        NotificationCenter.default.post(end)
        field.delegate?.controlTextDidEndEditing?(end)
        if let action = field.action, let target = field.target {
            _ = target.perform(action, with: field)
        }
        field.sendAction(field.action, to: field.target)
        field.window?.makeFirstResponder(nil)
        return true
    }

    /// The unique formal `NSTextField` with accessibility identifier `id`, or
    /// `nil` when zero / duplicate matches. Exposes drawn visibility fields so
    /// a clear / hidden impostor cannot satisfy string-only checks.
    /// `isHidden` is true when the field, **any ancestor including `root`**, or
    /// `root`'s window (alpha / contentView) hides drawing — a status-item button
    /// with `alphaValue == 0` must not pass.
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
        var hidden = field.isHidden || field.alphaValue < 0.01
        // Include `root` itself — stopping *before* the button left alpha 0 unchecked.
        var ancestor: NSView? = field.superview
        while let current = ancestor {
            if current.isHidden || current.alphaValue < 0.01 {
                hidden = true
                break
            }
            if current === root { break }
            ancestor = current.superview
        }
        if root.isHidden || root.alphaValue < 0.01 {
            hidden = true
        }
        if let window = root.window {
            if window.alphaValue < 0.01 {
                hidden = true
            } else if let content = window.contentView,
                      content.isHidden || content.alphaValue < 0.01
            {
                hidden = true
            }
        }
        return (field.stringValue, field.textColor, hidden)
    }

    /// `NSImage` on the unique `NSImageView` with accessibility identifier `id`.
    static func imageViewImage(forIdentifier id: String, in root: NSView) -> NSImage? {
        var matches: [NSImageView] = []
        walk(root) { element in
            guard let view = element as? NSImageView else { return }
            guard identifier(of: view) == id else { return }
            matches.append(view)
        }
        guard matches.count == 1 else { return nil }
        return matches.first?.image
    }

    /// First `NSView` whose `accessibilityIdentifier()` equals `id` (subview walk;
    /// does not require the view to be an AX element).
    static func firstView(withIdentifier id: String, in root: NSView) -> NSView? {
        var match: NSView?
        walk(root) { element in
            guard match == nil, let view = element as? NSView else { return }
            guard identifier(of: view) == id else { return }
            match = view
        }
        return match
    }

    /// Unique visible `NSButton` for `id` inside `root`, or `nil` when missing,
    /// duplicated, transparent, hidden, or alpha-zero (self or ancestors incl. root).
    static func visibleButton(forIdentifier id: String, in root: NSView) -> NSButton? {
        var matches: [NSButton] = []
        walk(root) { element in
            guard let button = element as? NSButton else { return }
            guard identifier(of: button) == id else { return }
            matches.append(button)
        }
        guard matches.count == 1, let button = matches.first else { return nil }
        if button.isTransparent || button.isHidden || button.alphaValue < 0.01 {
            return nil
        }
        var ancestor: NSView? = button.superview
        while let current = ancestor {
            if current.isHidden || current.alphaValue < 0.01 {
                return nil
            }
            if current === root { break }
            ancestor = current.superview
        }
        if root.isHidden || root.alphaValue < 0.01 {
            return nil
        }
        return button
    }

    /// Drawn text for the identified control: only the matching `NSTextField`'s
    /// own `stringValue` (same rules as `textFieldStringValue`).
    static func displayedString(forIdentifier id: String, in root: NSView) -> String? {
        textFieldStringValue(forIdentifier: id, in: root)
    }

    /// Accessibility value/label/title for `id` only when the matching element is
    /// actually visible (`NSView.isHidden == false`, alpha > 0, not AX-hidden).
    /// SwiftUI `.hidden()` on a formal `Text` must return `nil` here — frames,
    /// `rootView` data, and ideal-width reporters alone must not satisfy callers.
    static func visibleValue(forIdentifier id: String, in root: NSView) -> String? {
        if let field = textField(forIdentifier: id, in: root) {
            guard !field.isHidden else { return nil }
            if let color = field.textColor, color == .clear { return nil }
            return field.stringValue.isEmpty ? nil : field.stringValue
        }
        var match: String?
        walk(root) { element in
            guard match == nil, identifier(of: element) == id else { return }
            if let view = element as? NSView {
                if view.isHidden || view.alphaValue < 0.01 { return }
                // Ancestor chain must also be visible — include `root` so a
                // status-item button with alpha 0 cannot pass.
                var ancestor: NSView? = view.superview
                while let current = ancestor {
                    if current.isHidden || current.alphaValue < 0.01 { return }
                    if current === root { break }
                    ancestor = current.superview
                }
                if root.isHidden || root.alphaValue < 0.01 { return }
            } else {
                let object = element as AnyObject
                let hiddenSel = NSSelectorFromString("isAccessibilityHidden")
                if object.responds(to: hiddenSel),
                   let unmanaged = object.perform(hiddenSel),
                   let number = unmanaged.takeUnretainedValue() as? NSNumber,
                   number.boolValue
                {
                    return
                }
            }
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

    /// True when `rect` (in root coordinates) contains ink that differs from the
    /// panel background by more than `threshold` — empty clip shapes over a still-
    /// laid-out NSTextField must fail because stringValue/frame alone stay green.
    static func regionHasVisiblePixels(
        in root: NSView,
        rect: CGRect,
        threshold: Double = 18
    ) -> Bool {
        guard rect.width > 1, rect.height > 1, root.bounds.width > 1, root.bounds.height > 1 else {
            return false
        }
        guard let bitmap = SystemMonitorStyleFixtures.captureFormal(root) else { return false }
        return !SystemMonitorStyleFixtures.regionIsNearBackground(
            bitmap,
            rect: NSRect(x: rect.minX, y: rect.minY, width: rect.width, height: rect.height),
            contentBounds: root.bounds,
            threshold: threshold,
            isFlipped: root.isFlipped
        )
    }

    /// Frame of the first element with accessibility identifier `id`, in `root` coordinates.
    /// Prefers `NSView.convert`; falls back to `accessibilityFrame` for SwiftUI Text nodes.
    static func frame(forIdentifier id: String, in root: NSView) -> CGRect? {
        var match: CGRect?
        walk(root) { element in
            guard match == nil, identifier(of: element) == id else { return }
            match = frameInRoot(element, root: root)
        }
        return match
    }

    /// Frame of the first element whose accessibility label/title equals `name`.
    static func frame(labeled name: String, in root: NSView) -> CGRect? {
        var match: CGRect?
        walk(root) { element in
            guard match == nil else { return }
            let names = [label(of: element), title(of: element)]
            guard names.contains(where: { $0 == name }) else { return }
            match = frameInRoot(element, root: root)
        }
        return match
    }

    /// Like `frame(forIdentifier:in:)`, but in the host's **visible** (frame-local)
    /// coordinates: subtracts `root.bounds.origin` so shifting the formal hosting
    /// bounds origin by 320pt pushes content past the 320 viewport and fails.
    static func visibleFrame(forIdentifier id: String, in root: NSView) -> CGRect? {
        guard let boundsFrame = frame(forIdentifier: id, in: root) else { return nil }
        return visibleFrame(boundsFrame, in: root)
    }

    /// Like `frame(labeled:in:)`, in visible/frame-local coordinates.
    static func visibleFrame(labeled name: String, in root: NSView) -> CGRect? {
        guard let boundsFrame = frame(labeled: name, in: root) else { return nil }
        return visibleFrame(boundsFrame, in: root)
    }

    static func visibleFrame(_ boundsFrame: CGRect, in root: NSView) -> CGRect {
        CGRect(
            x: boundsFrame.minX - root.bounds.origin.x,
            y: boundsFrame.minY - root.bounds.origin.y,
            width: boundsFrame.width,
            height: boundsFrame.height
        )
    }

    private static func frameInRoot(_ element: Any, root: NSView) -> CGRect? {
        if let view = element as? NSView {
            return view.convert(view.bounds, to: root)
        }
        let object = element as AnyObject
        let sel = NSSelectorFromString("accessibilityFrame")
        guard object.responds(to: sel),
              let unmanaged = object.perform(sel)
        else { return nil }
        let value = unmanaged.takeUnretainedValue()
        guard let rectValue = value as? NSValue else { return nil }
        let screen = rectValue.rectValue
        guard let window = root.window else { return screen }
        let windowRect = window.convertFromScreen(screen)
        return root.convert(windowRect, from: nil)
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

    /// Scroll every `NSTableView` row into view so List cells (checkboxes) materialize.
    static func scrollAllTableRows(in root: NSView) {
        var tables: [NSTableView] = []
        walk(root) { element in
            if let table = element as? NSTableView {
                tables.append(table)
            }
        }
        for table in tables {
            let rows = table.numberOfRows
            guard rows > 0 else { continue }
            for row in 0..<rows {
                table.scrollRowToVisible(row)
            }
            table.layoutSubtreeIfNeeded()
        }
    }

    /// Invoke the formal List reorder path on macOS.
    /// Requires an `NSTableView` that actually exposes a row-move / reorder hook
    /// (SwiftUI only wires that when `List`/`ForEach` has a live `.onMove`). An
    /// independent `ChorusListMoveAnchor` left after `#if os(iOS) { .onMove }` is
    /// not enough — without the table hook this returns false.
    @discardableResult
    static func invokeStatusItemListOnMove(
        fromOffsets: IndexSet,
        toOffset: Int,
        in root: NSView,
        identifier: String = "status-item-list-onMove"
    ) -> Bool {
        guard formalListSupportsRowMove(in: root) else { return false }
        guard let from = fromOffsets.first else { return false }

        // Prefer AppKit data-source move (ObjC) — the hook SwiftUI List attaches.
        // Modules list only (default identifier); group list uses its own anchor id.
        if identifier == "status-item-list-onMove",
           let table = firstStatusItemOrderTable(in: root),
           moveRowViaDataSource(table: table, from: from, toOffset: toOffset)
        {
            return true
        }

        // Same action as `.onMove(perform:)`, only after the List table proved a
        // live move hook (see guard above).
        var anchor: ChorusListMoveAnchor.AnchorView?
        walk(root) { element in
            guard anchor == nil,
                  let view = element as? ChorusListMoveAnchor.AnchorView,
                  self.identifier(of: view) == identifier
            else { return }
            anchor = view
        }
        guard let anchor, let action = anchor.action else { return false }
        action(fromOffsets, toOffset)
        return true
    }

    /// `true` when a settings List table exposes a row-reorder hook that SwiftUI
    /// installs for `.onMove` (absent when that modifier is compiled out on macOS).
    static func formalListSupportsRowMove(in root: NSView) -> Bool {
        guard let table = firstStatusItemOrderTable(in: root) else { return false }
        let moveSel = NSSelectorFromString("tableView:moveRowAtIndex:toIndex:")
        if let dataSource = table.dataSource as? NSObject, dataSource.responds(to: moveSel) {
            return true
        }
        // Drag-reorder pasteboard types are also only registered with `.onMove`.
        return !table.registeredDraggedTypes.isEmpty
    }

    private static func firstStatusItemOrderTable(in root: NSView) -> NSTableView? {
        var match: NSTableView?
        walk(root) { element in
            guard match == nil,
                  let table = element as? NSTableView,
                  table.numberOfRows >= 2
            else { return }
            match = table
        }
        return match
    }

    private static func moveRowViaDataSource(
        table: NSTableView,
        from: Int,
        toOffset: Int
    ) -> Bool {
        // SwiftUI `onMove` `toOffset` is an insertion index in the pre-move array.
        // AppKit `moveRowAt:to:` wants the destination row index after removal when
        // moving downward — mirror that adjustment.
        var destination = toOffset
        if from < toOffset {
            destination = toOffset - 1
        }
        guard from != destination,
              from >= 0, from < table.numberOfRows,
              destination >= 0, destination < table.numberOfRows
        else { return false }

        let objcSel = NSSelectorFromString("tableView:moveRowAtIndex:toIndex:")
        guard let nsObject = table.dataSource as? NSObject,
              nsObject.responds(to: objcSel)
        else { return false }
        typealias MoveIMP = @convention(c) (
            AnyObject, Selector, NSTableView, Int, Int
        ) -> Void
        let imp = nsObject.method(for: objcSel)
        let call = unsafeBitCast(imp, to: MoveIMP.self)
        call(nsObject, objcSel, table, from, destination)
        return true
    }

    /// Press the formal status-item metric checkbox (`NSButton`) by identifier.
    @discardableResult
    static func pressStatusItemCheckbox(identifier id: String, in root: NSView) -> Bool {
        var button: NSButton?
        walk(root) { element in
            guard button == nil,
                  let match = element as? NSButton,
                  identifier(of: match) == id,
                  match.allowsMixedState || match.state == .on || match.state == .off
            else { return }
            // Prefer checkbox-style buttons (title cell type).
            if match.imagePosition == .imageLeft || match.bezelStyle == .regularSquare
                || String(describing: type(of: match.cell as Any)).contains("Button")
            {
                button = match
            } else if button == nil {
                button = match
            }
        }
        // Fallback: any NSButton with the identifier.
        if button == nil {
            walk(root) { element in
                guard button == nil,
                      let match = element as? NSButton,
                      identifier(of: match) == id
                else { return }
                button = match
            }
        }
        guard let button else { return false }
        button.performClick(nil)
        return true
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
            // NSTableColumn / similar AppKit helpers respond poorly to AX children
            // and throw unrecognized selector — never call without responds(to:).
            if current is NSTableColumn { continue }
            let object = current as AnyObject
            let childrenSel = NSSelectorFromString("accessibilityChildren")
            guard object.responds(to: childrenSel),
                  let unmanaged = object.perform(childrenSel)
            else { continue }
            let value = unmanaged.takeUnretainedValue()
            if let children = value as? [Any] {
                stack.append(contentsOf: children)
            } else if let children = value as? NSArray {
                for child in children {
                    stack.append(child)
                }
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
