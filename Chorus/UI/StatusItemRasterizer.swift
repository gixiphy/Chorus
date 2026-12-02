import AppKit
import SwiftUI

/// Flattens a SwiftUI status label into one non-template bitmap.
///
/// A live `NSHostingView` (or an `NSImage` drawing handler) on an `NSStatusItem`
/// button is laid out again inside `-[NSStatusItem _updateReplicants]`. That
/// snapshot dirties the button and AppKit schedules another delayed perform,
/// so the main thread stays in the replicant update even when the displayed
/// numbers have not changed. The bitmap is drawn once, off the status button,
/// and assigned only when the content changes.
@MainActor
enum StatusItemRasterizer {
    static func image<V: View>(
        of view: V,
        scale: CGFloat,
        appearance: NSAppearance
    ) -> NSImage? {
        let resolvedScale: CGFloat = scale <= 1.5 ? 1 : 2
        let scheme: ColorScheme = appearance.bestMatch(from: [.aqua, .darkAqua]) == .darkAqua
            ? .dark
            : .light
        let content = view.environment(\.colorScheme, scheme)
        var rendered: NSImage?
        appearance.performAsCurrentDrawingAppearance {
            let renderer = ImageRenderer(content: content)
            renderer.scale = resolvedScale
            renderer.isOpaque = false
            renderer.proposedSize = ProposedViewSize(width: nil, height: nil)
            rendered = renderer.nsImage
        }
        guard let rendered, rendered.size.width > 1, rendered.size.height > 1 else {
            return nil
        }
        rendered.isTemplate = false
        return rendered
    }
}
