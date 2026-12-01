import AppKit
import ChorusCore
import Foundation

/// Rasterized status-item glyphs (rings / bars / SF Symbol snapshots).
/// Images are painted once into an `NSBitmapImageRep` and cached — never via
/// `NSImage(size:flipped:drawingHandler:)` so status-item replicant snapshots
/// only read finished pixels.
@MainActor
enum SystemMonitorStatusGlyphRenderer {
    struct GlyphKey: Hashable {
        enum Kind: Hashable {
            case group(SystemMonitorStatusGroup)
            case metric(SystemMonitorMetric)
        }

        var kind: Kind
        var outerLevel: Int?
        var outerSecondary: Int?
        var outerTint: SystemMonitorStatusItemTint
        var outerSecondaryTint: SystemMonitorStatusItemTint?
        var outerShape: SystemMonitorStatusRingShape?
        var outerCharging: Bool
        var innerLevel: Int?
        var innerTint: SystemMonitorStatusItemTint
        var innerShape: SystemMonitorStatusRingShape?
        var innerCenterFilled: Bool?
        var ring: SystemMonitorRingStyle
        var appearance: SystemMonitorStatusAppearance
        var scale: CGFloat

        init(
            group: SystemMonitorStatusGroup,
            rings: SystemMonitorStatusRings,
            ring: SystemMonitorRingStyle,
            appearance: SystemMonitorStatusAppearance,
            scale: CGFloat
        ) {
            self.kind = .group(group)
            self.outerLevel = rings.outer.level
            self.outerSecondary = rings.outer.secondaryLevel
            self.outerTint = rings.outer.tint
            self.outerSecondaryTint = rings.outer.secondaryTint
            self.outerShape = rings.outer.shape
            self.outerCharging = rings.outer.isCharging
            self.innerLevel = rings.inner.level
            self.innerTint = rings.inner.tint
            self.innerShape = rings.inner.shape
            self.innerCenterFilled = rings.inner.centerFilled
            self.ring = ring
            self.appearance = appearance
            self.scale = scale <= 1.5 ? 1 : 2
        }

        init(
            metric: SystemMonitorMetric,
            gauge: SystemMonitorStatusGauge,
            ring: SystemMonitorRingStyle,
            appearance: SystemMonitorStatusAppearance,
            scale: CGFloat
        ) {
            self.kind = .metric(metric)
            self.outerLevel = gauge.level
            self.outerSecondary = gauge.secondaryLevel
            self.outerTint = gauge.tint
            self.outerSecondaryTint = gauge.secondaryTint
            self.outerShape = nil
            self.outerCharging = gauge.isCharging
            self.innerLevel = nil
            self.innerTint = .primary
            self.innerShape = nil
            self.innerCenterFilled = nil
            self.ring = ring
            self.appearance = appearance
            self.scale = scale <= 1.5 ? 1 : 2
        }
    }

    private static var cache: [GlyphKey: NSImage] = [:]
    private static let cacheLimit = 64

    /// Incremented only on cache miss (test seam).
    private(set) static var renderCountForTesting = 0

    static func resetCacheForTesting() {
        cache.removeAll(keepingCapacity: false)
        renderCountForTesting = 0
    }

    static func image(for key: GlyphKey) -> NSImage {
        if let cached = cache[key] { return cached }
        renderCountForTesting += 1
        let image = render(key)
        if cache.count >= cacheLimit {
            cache.removeAll(keepingCapacity: true)
        }
        cache[key] = image
        return image
    }

    private static func render(_ key: GlyphKey) -> NSImage {
        let size = CGFloat(key.ring.size.points)
        let pixel = Int((size * key.scale).rounded())
        let rep = NSBitmapImageRep(
            bitmapDataPlanes: nil,
            pixelsWide: max(pixel, 1),
            pixelsHigh: max(pixel, 1),
            bitsPerSample: 8,
            samplesPerPixel: 4,
            hasAlpha: true,
            isPlanar: false,
            colorSpaceName: .deviceRGB,
            bytesPerRow: 0,
            bitsPerPixel: 0
        )!
        rep.size = NSSize(width: size, height: size)

        let nsAppearance = NSAppearance(named: key.appearance == .dark ? .darkAqua : .aqua)!
        nsAppearance.performAsCurrentDrawingAppearance {
            NSGraphicsContext.saveGraphicsState()
            if let context = NSGraphicsContext(bitmapImageRep: rep) {
                NSGraphicsContext.current = context
                let cg = context.cgContext
                cg.clear(CGRect(x: 0, y: 0, width: size, height: size))
                switch key.kind {
                case .group(let group):
                    drawGroup(group, key: key, in: cg, size: size)
                case .metric(let metric):
                    drawMetric(metric, key: key, in: cg, size: size)
                }
            }
            NSGraphicsContext.restoreGraphicsState()
        }

        let image = NSImage(size: NSSize(width: size, height: size))
        image.addRepresentation(rep)
        image.isTemplate = false
        return image
    }

    // MARK: - Combined groups

    private static func drawGroup(
        _ group: SystemMonitorStatusGroup,
        key: GlyphKey,
        in cg: CGContext,
        size: CGFloat
    ) {
        let thickness = CGFloat(key.ring.thickness.points)
        let outerRadius = size / 2 - thickness / 2 - 0.5
        let center = CGPoint(x: size / 2, y: size / 2)
        let trackAlpha: CGFloat = key.appearance == .dark ? 0.28 : 0.18
        let label = NSColor.labelColor.withAlphaComponent(trackAlpha).cgColor

        // Outer ring
        let outerShape = key.outerShape ?? .continuous
        switch outerShape {
        case .continuous:
            strokeTrack(cg, center: center, radius: outerRadius, width: thickness, color: label)
            if let level = key.outerLevel {
                strokeArc(
                    cg,
                    center: center,
                    radius: outerRadius,
                    width: thickness,
                    fraction: CGFloat(level) / 20.0,
                    color: color(for: key.outerTint, mode: key.ring.colorMode, appearance: key.appearance)
                )
                if key.outerCharging {
                    let angle = CGFloat.pi / 2 - 2 * .pi * CGFloat(level) / 20.0
                    let tip = CGPoint(
                        x: center.x + cos(angle) * outerRadius,
                        y: center.y + sin(angle) * outerRadius
                    )
                    cg.setFillColor(color(for: key.outerTint, mode: key.ring.colorMode, appearance: key.appearance))
                    cg.fillEllipse(in: CGRect(x: tip.x - 0.75, y: tip.y - 0.75, width: 1.5, height: 1.5))
                }
            }
        case .dashedTrack:
            strokeDashedTrack(cg, center: center, radius: outerRadius, width: thickness, color: label)
        case .networkHalves:
            strokeTrack(cg, center: center, radius: outerRadius, width: thickness, color: label)
            let down = CGFloat(key.outerLevel ?? 0) / 5.0
            let up = CGFloat(key.outerSecondary ?? 0) / 5.0
            let gap: CGFloat = 1.5 * .pi / 180 * size // ~1.5pt gap at default
            let halfSpan = .pi - gap
            // Left half (↓): from 6 o'clock toward 12, counterclockwise in UIKit? CG y-up: 6 o'clock = -π/2
            // Plan: each half grows from 6 o'clock toward 12.
            let downColor = color(
                for: key.outerTint,
                mode: key.ring.colorMode,
                appearance: key.appearance
            )
            let upColor = color(
                for: key.outerSecondaryTint ?? .primary,
                mode: key.ring.colorMode,
                appearance: key.appearance
            )
            // Left (↓): bottom → left → top (counterclockwise, positive delta).
            strokeArcRange(
                cg,
                center: center,
                radius: outerRadius,
                width: thickness,
                start: -.pi / 2,
                delta: halfSpan * down,
                color: downColor
            )
            // Right (↑): bottom → right → top (clockwise, negative delta).
            strokeArcRange(
                cg,
                center: center,
                radius: outerRadius,
                width: thickness,
                start: -.pi / 2,
                delta: -halfSpan * up,
                color: upColor
            )
            if group == .networkWiFi {
                // Corner ticks ▼ / ▲
                drawTriangle(cg, at: CGPoint(x: center.x - outerRadius * 0.55, y: center.y - outerRadius * 0.55), up: false, size: 3, color: downColor)
                drawTriangle(cg, at: CGPoint(x: center.x + outerRadius * 0.55, y: center.y + outerRadius * 0.55), up: true, size: 3, color: upColor)
            }
        case .segmented:
            break
        }

        // Inner ring
        let innerWidth = max(1, thickness * 0.75)
        let innerRadius = outerRadius - thickness / 2 - 1 - innerWidth / 2
        let innerShape = key.innerShape ?? .continuous
        switch innerShape {
        case .continuous:
            strokeTrack(cg, center: center, radius: innerRadius, width: innerWidth, color: label)
            if let level = key.innerLevel {
                let denom: CGFloat = (group == .batteryThermal && key.innerShape == .continuous) ? 20 : 20
                strokeArc(
                    cg,
                    center: center,
                    radius: innerRadius,
                    width: innerWidth,
                    fraction: CGFloat(level) / denom,
                    color: color(for: key.innerTint, mode: key.ring.colorMode, appearance: key.appearance)
                )
            }
        case .segmented:
            drawSegmentedRing(
                cg,
                center: center,
                radius: innerRadius,
                width: innerWidth,
                lit: key.innerLevel ?? 0,
                total: 4,
                litColor: color(for: key.innerTint, mode: key.ring.colorMode, appearance: key.appearance),
                trackColor: label
            )
        case .dashedTrack:
            strokeDashedTrack(cg, center: center, radius: innerRadius, width: innerWidth, color: label)
        case .networkHalves:
            break
        }

        if let filled = key.innerCenterFilled {
            let dot: CGFloat = 2
            let rect = CGRect(x: center.x - dot / 2, y: center.y - dot / 2, width: dot, height: dot)
            cg.setStrokeColor(color(for: .primary, mode: key.ring.colorMode, appearance: key.appearance))
            if filled {
                cg.setFillColor(color(for: .primary, mode: key.ring.colorMode, appearance: key.appearance))
                cg.fillEllipse(in: rect)
            } else {
                cg.setLineWidth(0.8)
                cg.strokeEllipse(in: rect)
            }
        }
    }

    // MARK: - Single metrics

    private static func drawMetric(
        _ metric: SystemMonitorMetric,
        key: GlyphKey,
        in cg: CGContext,
        size: CGFloat
    ) {
        switch metric {
        case .network:
            drawNetworkBars(key: key, in: cg, size: size)
        case .wifiSignal:
            drawSymbol("wifi", variable: Double(key.outerLevel ?? 0) / 4.0, key: key, in: cg, size: size)
        case .cpu:
            drawSymbol("cpu", variable: nil, key: key, in: cg, size: size)
        case .gpu:
            drawSymbol("cube", variable: nil, key: key, in: cg, size: size)
        case .memory:
            drawSymbol("memorychip", variable: nil, key: key, in: cg, size: size)
        case .disk:
            drawSymbol("internaldrive", variable: nil, key: key, in: cg, size: size)
        case .thermal:
            drawSymbol("thermometer.medium", variable: nil, key: key, in: cg, size: size)
        case .battery:
            drawBatteryFill(key: key, in: cg, size: size)
        default:
            break
        }
    }

    private static func drawNetworkBars(key: GlyphKey, in cg: CGContext, size: CGFloat) {
        let down = CGFloat(key.outerLevel ?? 0) / 5.0
        let up = CGFloat(key.outerSecondary ?? 0) / 5.0
        let barWidth: CGFloat = max(2, size * 0.22)
        let gap: CGFloat = 2
        let maxHeight = size - 2
        let downColor = color(for: key.outerTint, mode: key.ring.colorMode, appearance: key.appearance)
        let upColor = color(
            for: key.outerSecondaryTint ?? .primary,
            mode: key.ring.colorMode,
            appearance: key.appearance
        )
        let leftX = size / 2 - gap / 2 - barWidth
        let rightX = size / 2 + gap / 2
        let downHeight = max(1, maxHeight * down)
        let upHeight = max(1, maxHeight * up)
        cg.setFillColor(downColor)
        cg.fill(CGRect(x: leftX, y: 1, width: barWidth, height: downHeight))
        drawTriangle(cg, at: CGPoint(x: leftX + barWidth / 2, y: 2), up: false, size: 2.5, color: downColor)
        cg.setFillColor(upColor)
        cg.fill(CGRect(x: rightX, y: size - 1 - upHeight, width: barWidth, height: upHeight))
        drawTriangle(cg, at: CGPoint(x: rightX + barWidth / 2, y: size - 2), up: true, size: 2.5, color: upColor)
    }

    private static func drawBatteryFill(key: GlyphKey, in cg: CGContext, size: CGFloat) {
        let tint = color(for: key.outerTint, mode: key.ring.colorMode, appearance: key.appearance)
        let body = CGRect(x: 2, y: size * 0.28, width: size - 6, height: size * 0.44)
        let tip = CGRect(x: body.maxX, y: body.midY - 1.5, width: 2, height: 3)
        cg.setStrokeColor(tint)
        cg.setLineWidth(1)
        let path = CGPath(roundedRect: body, cornerWidth: 2, cornerHeight: 2, transform: nil)
        cg.addPath(path)
        cg.strokePath()
        cg.fill(tip)
        if let level = key.outerLevel {
            let inset: CGFloat = 1.5
            let fillWidth = max(0, (body.width - inset * 2) * CGFloat(level) / 20.0)
            let fill = CGRect(
                x: body.minX + inset,
                y: body.minY + inset,
                width: fillWidth,
                height: body.height - inset * 2
            )
            cg.setFillColor(tint)
            cg.fill(fill)
        }
    }

    private static func drawSymbol(
        _ name: String,
        variable: Double?,
        key: GlyphKey,
        in cg: CGContext,
        size: CGFloat
    ) {
        let pointSize = size * 0.72
        let config = NSImage.SymbolConfiguration(pointSize: pointSize, weight: .regular)
        // Prefer a variable-value symbol when the SDK exposes it; otherwise fall back.
        let symbol: NSImage?
        if let variable,
           let base = NSImage(systemSymbolName: name, variableValue: variable, accessibilityDescription: nil) {
            symbol = base.withSymbolConfiguration(config)
        } else {
            _ = variable
            symbol = NSImage(systemSymbolName: name, accessibilityDescription: nil)?
                .withSymbolConfiguration(config)
        }
        guard let symbol else { return }
        let tint = NSColor(cgColor: color(
            for: key.outerTint,
            mode: key.ring.colorMode,
            appearance: key.appearance
        )) ?? .labelColor
        // Template SF Symbols ignore `tint.set()` under `draw(in:)` into a bitmap —
        // color first, then composite, so dark menu bars and status tints stay visible.
        let tinted = symbol
            .withSymbolConfiguration(.init(paletteColors: [tint]))
            ?? symbol
        let rect = CGRect(
            x: (size - size * 0.85) / 2,
            y: (size - size * 0.85) / 2,
            width: size * 0.85,
            height: size * 0.85
        )
        cg.saveGState()
        tinted.draw(in: rect, from: .zero, operation: .sourceOver, fraction: 1.0)
        cg.restoreGState()
    }

    // MARK: - Drawing helpers

    private static func strokeTrack(
        _ cg: CGContext,
        center: CGPoint,
        radius: CGFloat,
        width: CGFloat,
        color: CGColor
    ) {
        cg.setStrokeColor(color)
        cg.setLineWidth(width)
        cg.setLineCap(.round)
        cg.addArc(center: center, radius: radius, startAngle: 0, endAngle: 2 * .pi, clockwise: false)
        cg.strokePath()
    }

    private static func strokeDashedTrack(
        _ cg: CGContext,
        center: CGPoint,
        radius: CGFloat,
        width: CGFloat,
        color: CGColor
    ) {
        cg.saveGState()
        cg.setStrokeColor(color)
        cg.setLineWidth(width)
        cg.setLineDash(phase: 0, lengths: [2, 2])
        cg.addArc(center: center, radius: radius, startAngle: 0, endAngle: 2 * .pi, clockwise: false)
        cg.strokePath()
        cg.restoreGState()
    }

    private static func strokeArc(
        _ cg: CGContext,
        center: CGPoint,
        radius: CGFloat,
        width: CGFloat,
        fraction: CGFloat,
        color: CGColor
    ) {
        let clamped = min(1, max(0, fraction))
        guard clamped > 0 else { return }
        // 12 o'clock clockwise.
        let start = CGFloat.pi / 2
        let end = start - 2 * .pi * clamped
        cg.setStrokeColor(color)
        cg.setLineWidth(width)
        cg.setLineCap(.round)
        cg.addArc(center: center, radius: radius, startAngle: start, endAngle: end, clockwise: true)
        cg.strokePath()
    }

    private static func strokeArcRange(
        _ cg: CGContext,
        center: CGPoint,
        radius: CGFloat,
        width: CGFloat,
        start: CGFloat,
        delta: CGFloat,
        color: CGColor
    ) {
        guard abs(delta) > 0.001 else { return }
        cg.setStrokeColor(color)
        cg.setLineWidth(width)
        cg.setLineCap(.butt)
        cg.addArc(
            center: center,
            radius: radius,
            startAngle: start,
            endAngle: start + delta,
            clockwise: delta < 0
        )
        cg.strokePath()
    }

    private static func drawSegmentedRing(
        _ cg: CGContext,
        center: CGPoint,
        radius: CGFloat,
        width: CGFloat,
        lit: Int,
        total: Int,
        litColor: CGColor,
        trackColor: CGColor
    ) {
        let gap: CGFloat = 0.18
        let span = (2 * .pi / CGFloat(total)) - gap
        for index in 0..<total {
            let start = CGFloat.pi / 2 - CGFloat(index) * (span + gap) - gap / 2
            let color = index < lit ? litColor : trackColor
            cg.setStrokeColor(color)
            cg.setLineWidth(width)
            cg.setLineCap(.butt)
            cg.addArc(
                center: center,
                radius: radius,
                startAngle: start,
                endAngle: start - span,
                clockwise: true
            )
            cg.strokePath()
        }
    }

    private static func drawTriangle(
        _ cg: CGContext,
        at point: CGPoint,
        up: Bool,
        size: CGFloat,
        color: CGColor
    ) {
        cg.setFillColor(color)
        let path = CGMutablePath()
        if up {
            path.move(to: CGPoint(x: point.x, y: point.y + size / 2))
            path.addLine(to: CGPoint(x: point.x - size / 2, y: point.y - size / 2))
            path.addLine(to: CGPoint(x: point.x + size / 2, y: point.y - size / 2))
        } else {
            path.move(to: CGPoint(x: point.x, y: point.y - size / 2))
            path.addLine(to: CGPoint(x: point.x - size / 2, y: point.y + size / 2))
            path.addLine(to: CGPoint(x: point.x + size / 2, y: point.y + size / 2))
        }
        path.closeSubpath()
        cg.addPath(path)
        cg.fillPath()
    }

    private static func resolvedColor(_ color: NSColor) -> CGColor {
        color.cgColor
    }

    private static func color(
        for tint: SystemMonitorStatusItemTint,
        mode: SystemMonitorRingColorMode,
        appearance: SystemMonitorStatusAppearance
    ) -> CGColor {
        _ = appearance
        if mode == .monochrome {
            return NSColor.labelColor.cgColor
        }
        switch tint {
        case .primary, .secondary:
            return NSColor.labelColor.cgColor
        case .warning:
            return NSColor.systemOrange.cgColor
        case .critical:
            return NSColor.systemRed.cgColor
        case .unavailable:
            return NSColor.secondaryLabelColor.cgColor
        }
    }
}
