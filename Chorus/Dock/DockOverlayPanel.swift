import AppKit
import ChorusCore
import SwiftUI

@MainActor
protocol DockOverlayPresenting: AnyObject {
    var isVisible: Bool { get }
    func show(_ layout: DockOverlayLayout)
    func hide()
}

/// Optional probe sink mounted inside the formal panel content (not a second host).
@MainActor
enum DockOverlayPanelTesting {
    static var probeSink: ChorusRenderProbeSink?
    /// Frames reported by the formal overlay tiles/count (panel-local coordinates).
    static var reportedFrames: [String: CGRect] = [:]
    /// When set, `show` uses this shell width instead of the screen-derived cap.
    static var forcedMaxWidth: CGFloat?
}

/// Reports a formal control's frame in the overlay root coordinate space.
private struct DockOverlayFrameReporter: View {
    let id: String

    var body: some View {
        GeometryReader { geo in
            Color.clear.preference(
                key: DockOverlayFramePreferenceKey.self,
                value: [id: geo.frame(in: .named("dock-overlay-root"))]
            )
        }
    }
}

private struct DockOverlayFramePreferenceKey: PreferenceKey {
    static var defaultValue: [String: CGRect] { [:] }
    static func reduce(value: inout [String: CGRect], nextValue: () -> [String: CGRect]) {
        value.merge(nextValue(), uniquingKeysWith: { _, new in new })
    }
}

@MainActor
final class DockOverlayPanelPresenter: DockOverlayPresenting {
    private var panel: NSPanel?
    /// Reflects the real panel; not a free-standing bool tests can set independently.
    var isVisible: Bool { panel?.isVisible == true }
    /// Formal panel used by show/hide — tests must inspect this, not a stand-in NSPanel.
    var panelForTesting: NSPanel? { panel }
    var onSelect: ((DockAppEntry) -> Void)?

    func show(_ layout: DockOverlayLayout) {
        let maxWidth: CGFloat
        if let forced = DockOverlayPanelTesting.forcedMaxWidth {
            maxWidth = forced
        } else if let screen = NSScreen.main ?? NSScreen.screens.first {
            maxWidth = min(900, screen.visibleFrame.width - 40)
        } else {
            maxWidth = 900
        }
        let view = DockOverlayView(layout: layout, maxContentWidth: maxWidth) { [weak self] entry in
            self?.onSelect?(entry)
        }
        let hosting: NSHostingView<AnyView>
        if let sink = DockOverlayPanelTesting.probeSink {
            hosting = NSHostingView(
                rootView: AnyView(ChorusRenderProbeHost(sink: sink, content: view))
            )
        } else {
            hosting = NSHostingView(rootView: AnyView(view))
        }
        let fitting = hosting.fittingSize
        // Width capped to the visible shell; height follows wrapped rows so tiles stay visible.
        // Tests may force an exact shell width (e.g. 900pt) via `forcedMaxWidth`.
        let clampedWidth =
            DockOverlayPanelTesting.forcedMaxWidth != nil
            ? maxWidth
            : min(max(fitting.width, 120), maxWidth)
        let clamped = CGSize(
            width: clampedWidth,
            height: max(fitting.height, 80)
        )
        hosting.frame = CGRect(origin: .zero, size: clamped)

        let panel = ensurePanel()
        panel.contentView = hosting
        if let screen = NSScreen.main ?? NSScreen.screens.first {
            let origin = CGPoint(
                x: screen.visibleFrame.midX - clamped.width / 2,
                y: screen.visibleFrame.midY - clamped.height / 2
            )
            panel.setFrame(CGRect(origin: origin, size: clamped), display: true)
        } else {
            panel.setContentSize(clamped)
        }
        panel.orderFrontRegardless()
    }

    func hide() {
        panel?.orderOut(nil)
    }

    private func ensurePanel() -> NSPanel {
        if let panel { return panel }
        let created = NSPanel(
            contentRect: CGRect(x: 0, y: 0, width: 640, height: 220),
            styleMask: [.borderless, .nonactivatingPanel],
            backing: .buffered,
            defer: false
        )
        created.isOpaque = false
        created.backgroundColor = .clear
        created.hasShadow = true
        created.level = .floating
        created.collectionBehavior = [.canJoinAllSpaces, .fullScreenAuxiliary]
        created.becomesKeyOnlyIfNeeded = true
        created.isReleasedWhenClosed = false
        panel = created
        return created
    }
}

struct DockOverlayView: View {
    let layout: DockOverlayLayout
    /// Visible shell width (≤900, and narrower on small screens).
    var maxContentWidth: CGFloat = 900
    var onSelect: (DockAppEntry) -> Void

    private var labeledColumns: Int {
        Self.columns(itemWidth: 72, spacing: 10, maxWidth: maxContentWidth)
    }

    private var overflowColumns: Int {
        Self.columns(itemWidth: 56, spacing: 8, maxWidth: maxContentWidth)
    }

    /// Eager rows sized so a full row never exceeds `maxContentWidth`.
    static func columns(itemWidth: CGFloat, spacing: CGFloat, maxWidth: CGFloat) -> Int {
        let inner = max(1, maxWidth - 32) // horizontal padding
        let count = Int(floor((inner + spacing) / (itemWidth + spacing)))
        return max(1, count)
    }

    var body: some View {
        // Wrap by measured width (no fixed 11/14 that overflow 900pt).
        VStack(alignment: .leading, spacing: 12) {
            ForEach(
                Array(chunked(layout.labeled, size: labeledColumns).enumerated()),
                id: \.offset
            ) { _, row in
                HStack(alignment: .top, spacing: 10) {
                    ForEach(Array(row.enumerated()), id: \.offset) { _, tile in
                        labeledTile(tile)
                    }
                }
            }

            if layout.overflowCount > 0 {
                ForEach(
                    Array(
                        chunked(Array(layout.overflow.enumerated()), size: overflowColumns)
                            .enumerated()
                    ),
                    id: \.offset
                ) { _, row in
                    HStack(alignment: .center, spacing: 8) {
                        ForEach(row, id: \.offset) { index, tile in
                            // Overflow path: badge stays nil; probe below reads the same argument.
                            tileButton(tile, faded: true, badge: nil, overflowIndex: index)
                                .background(DockOverlayFrameReporter(id: "dock-overlay-overflow-tile-\(index)"))
                                .chorusRenderProbe(
                                    "dock-overlay-overflow-tile-\(index):\(tile.entry.displayName)"
                                )
                                .accessibilityIdentifier("dock-overlay-overflow-tile-\(index)")
                        }
                    }
                }
                Text("另有 \(layout.overflowCount) 個 App 未標 F 鍵")
                    .font(.caption)
                    .foregroundStyle(.secondary)
                    .background(DockOverlayFrameReporter(id: "dock-overlay-overflow-count"))
                    .chorusRenderProbe("dock-overlay-overflow:\(layout.overflowCount)")
                    .accessibilityIdentifier("dock-overlay-overflow-count")
            }

            VStack(alignment: .leading, spacing: 4) {
                Text("Esc 關閉・8 秒後自動關閉")
                    .font(.caption2)
                    .foregroundStyle(.secondary)
                Text("若 F 鍵會調亮度或音量，請按住 fn 再按 F 鍵；或到「系統設定 › 鍵盤 › 鍵盤快速鍵 › 功能鍵」開啟「將 F1、F2 等鍵作為標準功能鍵」。")
                    .font(.caption2)
                    .foregroundStyle(.secondary)
                    .fixedSize(horizontal: false, vertical: true)
            }
        }
        .padding(16)
        .background(.ultraThinMaterial, in: RoundedRectangle(cornerRadius: 14, style: .continuous))
        .frame(maxWidth: maxContentWidth)
        .fixedSize(horizontal: false, vertical: true)
        .coordinateSpace(name: "dock-overlay-root")
        .onPreferenceChange(DockOverlayFramePreferenceKey.self) { frames in
            DockOverlayPanelTesting.reportedFrames = frames
        }
    }

    @ViewBuilder
    private func labeledTile(_ tile: DockOverlayTile) -> some View {
        let number = tile.functionKeyNumber
        let badge = number.map { "F\($0)" }
        tileButton(tile, faded: false, badge: badge)
            .background(DockOverlayFrameReporter(id: "dock-overlay-tile-F\(number ?? 0)"))
            .chorusRenderProbe(
                "dock-overlay-tile-F\(number ?? 0):\(tile.entry.displayName)"
            )
            .accessibilityIdentifier("dock-overlay-tile-F\(number ?? 0)")
    }

    private func chunked<T>(_ items: [T], size: Int) -> [[T]] {
        guard size > 0, !items.isEmpty else { return items.isEmpty ? [] : [items] }
        return stride(from: 0, to: items.count, by: size).map {
            Array(items[$0..<min($0 + size, items.count)])
        }
    }

    @ViewBuilder
    private func tileButton(
        _ tile: DockOverlayTile,
        faded: Bool,
        badge: String?,
        overflowIndex: Int? = nil
    ) -> some View {
        Button {
            onSelect(tile.entry)
        } label: {
            VStack(spacing: 4) {
                ZStack(alignment: .topTrailing) {
                    Image(nsImage: NSWorkspace.shared.icon(forFile: tile.entry.identity.appURL.path))
                        .resizable()
                        .frame(width: faded ? 36 : 48, height: faded ? 36 : 48)
                        .opacity(tile.entry.availability == .unavailable || faded ? 0.45 : 1)
                    // Badge probe lives on the badge Text — nil badge drops F1–F12 tokens.
                    if let badge {
                        Text(badge)
                            .font(.caption2.weight(.semibold))
                            .padding(.horizontal, 5)
                            .padding(.vertical, 2)
                            .background(.thinMaterial, in: Capsule())
                            .offset(x: 6, y: -6)
                            .chorusRenderProbe("dock-overlay-badge-\(badge)")
                            .accessibilityIdentifier("dock-overlay-badge-\(badge)")
                    }
                }
                Text(tile.entry.displayName)
                    .font(.caption2)
                    .lineLimit(1)
                    .frame(width: faded ? 56 : 72)
                if tile.entry.isRunning {
                    Circle()
                        .fill(.primary.opacity(0.7))
                        .frame(width: 4, height: 4)
                } else {
                    Color.clear.frame(width: 4, height: 4)
                }
            }
        }
        .buttonStyle(.plain)
        // Per-overflow-tile badge token — changing badge: nil → "F1" flips this value.
        .modifier(DockOverlayOverflowBadgeProbe(index: overflowIndex, badge: badge))
    }
}

/// Emits one token per overflow tile from the same `badge` argument `tileButton` draws.
private struct DockOverlayOverflowBadgeProbe: ViewModifier {
    var index: Int?
    var badge: String?

    @ViewBuilder
    func body(content: Content) -> some View {
        if let index {
            content.chorusRenderProbe("dock-overlay-overflow-badge-\(index):\(badge ?? "")")
        } else {
            content
        }
    }
}
