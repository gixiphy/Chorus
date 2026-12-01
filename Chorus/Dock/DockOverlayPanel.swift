import AppKit
import ChorusCore
import SwiftUI

@MainActor
protocol DockOverlayPresenting: AnyObject {
    var isVisible: Bool { get }
    /// Seconds shown in the footer hint and used for auto-dismiss copy.
    var dismissSeconds: Int { get set }
    func show(_ layout: DockOverlayLayout)
    func hide()
}

/// Optional probe sink mounted inside the formal panel content (not a second host).
@MainActor
enum DockOverlayPanelTesting {
    static var probeSink: ChorusRenderProbeSink?
    /// Frames reported by the formal overlay tiles/count (panel-local coordinates).
    static var reportedFrames: [String: CGRect] = [:]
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
    static let fixedContentSize = CGSize(width: 888, height: 520)

    private var panel: NSPanel?
    /// Reflects the real panel; not a free-standing bool tests can set independently.
    var isVisible: Bool { panel?.isVisible == true }
    /// Formal panel used by show/hide — tests must inspect this, not a stand-in NSPanel.
    var panelForTesting: NSPanel? { panel }
    var onSelect: ((DockAppEntry) -> Void)?
    /// Bundle IDs currently hidden by menu-bar tidy (for overlay badge).
    var hiddenMenuBarBundleIDs: () -> Set<String> = { [] }
    var dismissSeconds: Int = DockSettings.defaultDismissSeconds

    func show(_ layout: DockOverlayLayout) {
        let screen = Self.screenUnderCursor()
        let visible = screen?.visibleFrame
            ?? CGRect(x: 0, y: 0, width: 1280, height: 800)
        let base = Self.fixedContentSize
        let scale: CGFloat
        if visible.width < base.width + 40 {
            scale = max(0.4, (visible.width - 40) / base.width)
        } else {
            scale = 1
        }
        let contentSize = CGSize(width: base.width * scale, height: base.height * scale)
        let hiddenIDs = hiddenMenuBarBundleIDs()

        let view = DockOverlayView(
            layout: layout,
            scale: scale,
            hiddenMenuBarBundleIDs: hiddenIDs,
            dismissSeconds: dismissSeconds
        ) { [weak self] entry in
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
        hosting.frame = CGRect(origin: .zero, size: contentSize)

        let panel = ensurePanel()
        panel.contentView = hosting
        let origin = CGPoint(
            x: visible.midX - contentSize.width / 2,
            y: visible.midY - contentSize.height / 2
        )
        panel.setFrame(CGRect(origin: origin, size: contentSize), display: true)
        panel.orderFrontRegardless()
    }

    func hide() {
        panel?.orderOut(nil)
    }

    static func screenUnderCursor() -> NSScreen? {
        let mouse = NSEvent.mouseLocation
        return NSScreen.screens.first { $0.frame.contains(mouse) }
            ?? NSScreen.screens.first
    }

    private func ensurePanel() -> NSPanel {
        if let panel { return panel }
        let created = NSPanel(
            contentRect: CGRect(origin: .zero, size: Self.fixedContentSize),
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
    var scale: CGFloat = 1
    var hiddenMenuBarBundleIDs: Set<String> = []
    var dismissSeconds: Int = DockSettings.defaultDismissSeconds
    var onSelect: (DockAppEntry) -> Void

    private let iconSize: CGFloat = 64
    private let spacing: CGFloat = 8

    var body: some View {
        VStack(alignment: .leading, spacing: 12) {
            ForEach(Array(DockOverlayKeyboardOrder.rows.enumerated()), id: \.offset) { _, range in
                let start = range.lowerBound
                let end = min(range.upperBound, layout.labeled.count)
                let tiles = start < end ? Array(layout.labeled[start..<end]) : []
                // Pad empty slots so each keyboard row keeps a fixed width.
                iconRow(tiles: tiles, padTo: range.count)
            }

            if layout.overflowCount > 0 {
                ScrollView(.horizontal, showsIndicators: false) {
                    HStack(alignment: .center, spacing: spacing) {
                        ForEach(Array(layout.overflow.enumerated()), id: \.offset) { index, tile in
                            tileButton(tile, faded: true, badge: nil, overflowIndex: index)
                                .background(DockOverlayFrameReporter(id: "dock-overlay-overflow-tile-\(index)"))
                                .chorusRenderProbe(
                                    "dock-overlay-overflow-tile-\(index):\(tile.entry.displayName)"
                                )
                                .accessibilityIdentifier("dock-overlay-overflow-tile-\(index)")
                        }
                    }
                }
                Text("另有 \(layout.overflowCount) 個 App 未標快捷鍵")
                    .font(.caption)
                    .foregroundStyle(.secondary)
                    .background(DockOverlayFrameReporter(id: "dock-overlay-overflow-count"))
                    .chorusRenderProbe("dock-overlay-overflow:\(layout.overflowCount)")
                    .accessibilityIdentifier("dock-overlay-overflow-count")
            }

            VStack(alignment: .leading, spacing: 4) {
                Text("按對應按鍵開啟 App。按 Esc，或等大約 \(dismissSeconds) 秒，就會關掉。")
                    .font(.caption2)
                    .foregroundStyle(.secondary)
                    .fixedSize(horizontal: false, vertical: true)
            }
        }
        .padding(16)
        .frame(
            width: DockOverlayPanelPresenter.fixedContentSize.width,
            height: DockOverlayPanelPresenter.fixedContentSize.height,
            alignment: .topLeading
        )
        .chorusPanelSurface(cornerRadius: ChorusPanelChrome.overlayCornerRadius)
        .scaleEffect(scale, anchor: .topLeading)
        .frame(
            width: DockOverlayPanelPresenter.fixedContentSize.width * scale,
            height: DockOverlayPanelPresenter.fixedContentSize.height * scale,
            alignment: .topLeading
        )
        .coordinateSpace(name: "dock-overlay-root")
        .onPreferenceChange(DockOverlayFramePreferenceKey.self) { frames in
            DockOverlayPanelTesting.reportedFrames = frames
        }
    }

    @ViewBuilder
    private func iconRow(tiles: [DockOverlayTile], padTo: Int) -> some View {
        HStack(alignment: .top, spacing: spacing) {
            ForEach(Array(tiles.enumerated()), id: \.offset) { _, tile in
                labeledTile(tile)
            }
            ForEach(tiles.count..<padTo, id: \.self) { _ in
                placeholderTile
            }
        }
    }

    private var placeholderTile: some View {
        RoundedRectangle(cornerRadius: 8, style: .continuous)
            .fill(Color.secondary.opacity(0.08))
            .frame(width: iconSize, height: iconSize + 24)
    }

    @ViewBuilder
    private func labeledTile(_ tile: DockOverlayTile) -> some View {
        let badge = tile.shortcut?.badgeLabel
        let probeID = badge.map { "K\($0)" } ?? "none"
        tileButton(tile, faded: false, badge: badge)
            .background(DockOverlayFrameReporter(id: "dock-overlay-tile-\(probeID)"))
            .chorusRenderProbe(
                "dock-overlay-tile-\(probeID):\(tile.entry.displayName)"
            )
            .accessibilityIdentifier("dock-overlay-tile-\(probeID)")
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
                        .frame(width: faded ? 36 : iconSize, height: faded ? 36 : iconSize)
                        .opacity(tile.entry.availability == .unavailable || faded ? 0.45 : 1)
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
                    if hiddenMenuBarBundleIDs.contains(tile.entry.identity.bundleIdentifier) {
                        Image(systemName: "menubar.rectangle")
                            .font(.system(size: 9, weight: .semibold))
                            .padding(3)
                            .background(.thinMaterial, in: Circle())
                            .offset(x: badge == nil ? 6 : -10, y: badge == nil ? -6 : 10)
                            .accessibilityLabel("選單列整理：顯示並按下")
                            .accessibilityIdentifier("dock-overlay-menubar-tidy-badge")
                    }
                }
                Text(tile.entry.displayName)
                    .font(.caption2)
                    .lineLimit(1)
                    .frame(width: faded ? 56 : iconSize)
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
        .modifier(DockOverlayOverflowBadgeProbe(index: overflowIndex, badge: badge))
        .accessibilityLabel(
            hiddenMenuBarBundleIDs.contains(tile.entry.identity.bundleIdentifier)
                ? "選單列整理：顯示並按下"
                : tile.entry.displayName
        )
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
