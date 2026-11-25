import AppKit
import ChorusCore
import SwiftUI

@MainActor
protocol DockOverlayPresenting: AnyObject {
    var isVisible: Bool { get }
    func show(_ layout: DockOverlayLayout)
    func hide()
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
        let view = DockOverlayView(layout: layout) { [weak self] entry in
            self?.onSelect?(entry)
        }
        let hosting = NSHostingView(rootView: view)
        hosting.frame.size = hosting.fittingSize

        let panel = ensurePanel()
        panel.contentView = hosting
        let size = hosting.fittingSize
        // Cap to main screen width so overflow wrapping / scrolling stays on-screen.
        let maxWidth: CGFloat
        if let screen = NSScreen.main ?? NSScreen.screens.first {
            maxWidth = min(900, screen.visibleFrame.width - 40)
            let clamped = CGSize(width: min(size.width, maxWidth), height: size.height)
            let origin = CGPoint(
                x: screen.visibleFrame.midX - clamped.width / 2,
                y: screen.visibleFrame.midY - clamped.height / 2
            )
            panel.setFrame(CGRect(origin: origin, size: clamped), display: true)
            hosting.frame = CGRect(origin: .zero, size: clamped)
        } else {
            let clamped = CGSize(width: min(size.width, 900), height: size.height)
            panel.setContentSize(clamped)
            hosting.frame = CGRect(origin: .zero, size: clamped)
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
    var onSelect: (DockAppEntry) -> Void

    /// Eager rows (not LazyVGrid) so probes/frames exist for every tile inside 900pt.
    private let labeledPerRow = 11
    private let overflowPerRow = 14

    var body: some View {
        VStack(alignment: .leading, spacing: 12) {
            ForEach(Array(chunked(layout.labeled, size: labeledPerRow).enumerated()), id: \.offset) { _, row in
                HStack(alignment: .top, spacing: 10) {
                    ForEach(Array(row.enumerated()), id: \.offset) { _, tile in
                        tileButton(tile, faded: false, badge: tile.functionKeyNumber.map { "F\($0)" })
                            // Unique prefix before ':' so ChorusRenderProbeSink keeps every F-tile.
                            .chorusRenderProbe(
                                "dock-overlay-tile-F\(tile.functionKeyNumber ?? 0):\(tile.entry.displayName)"
                            )
                            .accessibilityIdentifier(
                                "dock-overlay-tile-F\(tile.functionKeyNumber ?? 0)"
                            )
                    }
                }
            }

            if layout.overflowCount > 0 {
                ForEach(
                    Array(chunked(Array(layout.overflow.enumerated()), size: overflowPerRow).enumerated()),
                    id: \.offset
                ) { _, row in
                    HStack(alignment: .center, spacing: 8) {
                        ForEach(row, id: \.offset) { index, tile in
                            tileButton(tile, faded: true, badge: nil)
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
        .frame(maxWidth: 900)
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
        badge: String?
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
                    if let badge {
                        Text(badge)
                            .font(.caption2.weight(.semibold))
                            .padding(.horizontal, 5)
                            .padding(.vertical, 2)
                            .background(.thinMaterial, in: Capsule())
                            .offset(x: 6, y: -6)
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
    }
}
