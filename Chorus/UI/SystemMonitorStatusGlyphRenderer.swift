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
        var outerOnAC: Bool
        var outerCenterFilled: Bool?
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
            self.outerOnAC = rings.outer.isOnAC
            self.outerCenterFilled = rings.outer.centerFilled
            self.innerLevel = rings.inner.level
            self.innerTint = rings.inner.tint
            self.innerShape = rings.inner.shape
            self.innerCenterFilled = rings.inner.centerFilled
            // Combined Status Trio glyphs ignore the size/thickness picker.
            // Status-mode cpu/memory paint absolute colors (appearance stays in the key);
            // monochrome keeps the template path.
            let resolvedMode: SystemMonitorRingColorMode = {
                switch group {
                case .cpuGPU, .memoryDisk:
                    return ring.colorMode
                case .networkWiFi, .batteryThermal:
                    return .monochrome
                }
            }()
            _ = ring
            self.ring = SystemMonitorRingStyle(
                thickness: .regular,
                size: .large,
                colorMode: resolvedMode
            )
            switch group {
            case .networkWiFi, .batteryThermal:
                self.appearance = appearance
            case .cpuGPU, .memoryDisk:
                self.appearance = ring.colorMode == .status ? appearance : .light
            }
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
            self.outerOnAC = gauge.isOnAC
            self.outerCenterFilled = nil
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

    /// Combined groups always use Chorus Status Trio geometry (22pt), not the
    /// 14–18pt concentric dual-ring size picker.
    static let combinedSide: CGFloat = StatusIconRenderer.side

    /// Downlink (main arc / primary value) for network combined groups.
    static let networkDownColor = NSColor(calibratedRed: 0.20, green: 0.55, blue: 0.95, alpha: 1)
    /// Uplink (bottom arc / secondary value) for network combined groups.
    static let networkUpColor = NSColor(calibratedRed: 0.98, green: 0.55, blue: 0.18, alpha: 1)

    private static func render(_ key: GlyphKey) -> NSImage {
        let size: CGFloat = {
            switch key.kind {
            case .group: return combinedSide
            case .metric: return CGFloat(key.ring.size.points)
            }
        }()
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
        if case .group(let group) = key.kind {
            switch group {
            case .cpuGPU, .memoryDisk:
                // Status mode paints absolute colors; monochrome stays template-tinted.
                image.isTemplate = key.ring.colorMode == .monochrome
            case .networkWiFi, .batteryThermal:
                // Absolute colors (network blue/orange; thermal white/orange/red).
                image.isTemplate = false
            }
        } else {
            image.isTemplate = false
        }
        return image
    }

    // MARK: - Combined groups (Status Trio: main arc + bottom arc + center)

    private static var trioUnit: CGFloat { combinedSide / CGFloat(StatusIconGeometry.canvas) }
    private static var trioCenter: CGPoint {
        CGPoint(
            x: CGFloat(StatusIconGeometry.ringCenterX) * trioUnit,
            y: combinedSide - CGFloat(StatusIconGeometry.ringCenterY) * trioUnit
        )
    }
    private static var trioRadius: CGFloat { CGFloat(StatusIconGeometry.ringRadius) * trioUnit }
    private static var trioLineWidth: CGFloat { CGFloat(StatusIconGeometry.ringLineWidth) * trioUnit }
    private static var trioInactiveAlpha: CGFloat { CGFloat(StatusIcon.inactiveTrackAlpha) }

    private static func drawGroup(
        _ group: SystemMonitorStatusGroup,
        key: GlyphKey,
        in cg: CGContext,
        size: CGFloat
    ) {
        _ = size
        let mainTrackColor: NSColor
        let mainProgressColor: NSColor
        let bottomTrackColor: NSColor
        let bottomProgressColor: NSColor
        let centerColor: NSColor
        switch group {
        case .networkWiFi:
            mainTrackColor = networkDownColor
            mainProgressColor = networkDownColor
            bottomTrackColor = networkUpColor
            bottomProgressColor = networkUpColor
            centerColor = NSColor.labelColor
        case .batteryThermal:
            // Dark menu bar: white; light: foreground — so normal thermal stays readable.
            let primary = menuBarPrimary(for: key.appearance)
            mainTrackColor = primary
            mainProgressColor = primary
            centerColor = primary
            bottomTrackColor = primary
            bottomProgressColor = thermalAccent(tint: key.innerTint, primary: primary)
        case .cpuGPU, .memoryDisk:
            if key.ring.colorMode == .status {
                let primary = menuBarPrimary(for: key.appearance)
                mainTrackColor = primary
                bottomTrackColor = primary
                centerColor = primary
                mainProgressColor = SystemMonitorStatusPalette.menuBar(
                    key.outerTint, colorMode: .status, isText: false
                )
                bottomProgressColor = SystemMonitorStatusPalette.menuBar(
                    key.innerTint, colorMode: .status, isText: false
                )
            } else {
                // Black alpha for template tinting.
                mainTrackColor = .black
                mainProgressColor = .black
                bottomTrackColor = .black
                bottomProgressColor = .black
                centerColor = .black
            }
        }
        let mainProgress = trioProgress(
            level: key.outerLevel,
            shape: key.outerShape ?? .continuous,
            group: group,
            isOuter: true
        )
        let bottomProgress = trioProgress(
            level: key.innerLevel,
            shape: key.innerShape ?? .continuous,
            group: group,
            isOuter: false
        )

        cg.setLineCap(.round)
        strokeTrioMainTrack(in: cg, color: mainTrackColor)
        if let mainProgress {
            strokeTrioMainProgress(in: cg, progress: mainProgress, color: mainProgressColor)
        }
        strokeTrioBottomTrack(in: cg, color: bottomTrackColor)
        if let bottomProgress {
            strokeTrioBottomProgress(in: cg, progress: bottomProgress, color: bottomProgressColor)
        }

        let (symbolName, variable) = trioCenterSymbol(group: group, key: key)
        drawTrioCenterSymbol(name: symbolName, variable: variable, tint: centerColor, in: cg)
    }

    /// Foreground for absolute-color battery/thermal glyphs.
    private static func menuBarPrimary(for appearance: SystemMonitorStatusAppearance) -> NSColor {
        switch appearance {
        case .dark:
            return NSColor(calibratedWhite: 1, alpha: 1)
        case .light:
            return NSColor.labelColor
        }
    }

    /// Temperature text / bottom-arc accent: primary, systemOrange, or systemRed.
    private static func thermalAccent(
        tint: SystemMonitorStatusItemTint,
        primary: NSColor
    ) -> NSColor {
        switch tint {
        case .primary, .secondary, .normal:
            return primary
        case .warning, .caution:
            return tint == .caution
                ? SystemMonitorStatusPalette.caution
                : .systemOrange
        case .critical:
            return .systemRed
        case .unavailable:
            return .secondaryLabelColor
        }
    }

    private static func trioProgress(
        level: Int?,
        shape: SystemMonitorStatusRingShape,
        group: SystemMonitorStatusGroup,
        isOuter: Bool
    ) -> Double? {
        switch shape {
        case .dashedTrack:
            return nil
        case .networkHalves:
            // Legacy shape retained for cache keys; map level 0…5 onto the arc.
            guard let level else { return nil }
            return min(1, max(0, Double(level) / 5.0))
        case .segmented:
            guard let level else { return nil }
            return min(1, max(0, Double(level) / 4.0))
        case .continuous:
            guard let level else { return nil }
            if group == .networkWiFi {
                return min(1, max(0, Double(level) / 5.0))
            }
            _ = isOuter
            return min(1, max(0, Double(level) / 20.0))
        }
    }

    private static func trioCenterSymbol(
        group: SystemMonitorStatusGroup,
        key: GlyphKey
    ) -> (String, Double?) {
        switch group {
        case .cpuGPU:
            return ("cpu", nil)
        case .memoryDisk:
            return ("memorychip", nil)
        case .networkWiFi:
            // Ethernet: outer.centerFilled. Else Wi-Fi 0…4 on outer.secondaryLevel
            // (nil → wifi.slash). Display is 3 visible bars, not level/4.0.
            let icon = SystemMonitorNetworkCenterIcon.resolve(
                wifiLevel: key.outerSecondary,
                isEthernet: key.outerCenterFilled == true
            )
            return (icon.symbolName, icon.variableValue)
        case .batteryThermal:
            return (
                batterySymbolName(
                    level: key.outerLevel,
                    isCharging: key.outerCharging,
                    isOnAC: key.outerOnAC
                ),
                nil
            )
        }
    }

    private static func batterySymbolName(
        level: Int?,
        isCharging: Bool,
        isOnAC: Bool
    ) -> String {
        if isCharging { return "bolt.fill" }
        if isOnAC { return "powerplug.fill" }
        guard let level else { return "battery.0percent" }
        switch level {
        case ...2: return "battery.0percent"
        case 3...7: return "battery.25percent"
        case 8...12: return "battery.50percent"
        case 13...17: return "battery.75percent"
        default: return "battery.100percent"
        }
    }

    private static func strokeTrioMainTrack(in cg: CGContext, color: NSColor) {
        cg.setStrokeColor(color.withAlphaComponent(trioInactiveAlpha).cgColor)
        cg.setLineWidth(trioLineWidth)
        cg.addArc(
            center: trioCenter,
            radius: trioRadius,
            startAngle: trioMainAngle(progress: 0),
            endAngle: trioMainAngle(progress: 1),
            clockwise: true
        )
        cg.strokePath()
    }

    private static func strokeTrioMainProgress(in cg: CGContext, progress: Double, color: NSColor) {
        let clamped = min(max(progress, 0), 1)
        guard clamped > 0.001 else { return }
        cg.setStrokeColor(color.cgColor)
        cg.setLineWidth(trioLineWidth)
        cg.addArc(
            center: trioCenter,
            radius: trioRadius,
            startAngle: trioMainAngle(progress: 0),
            endAngle: trioMainAngle(progress: clamped),
            clockwise: true
        )
        cg.strokePath()
    }

    private static func strokeTrioBottomTrack(in cg: CGContext, color: NSColor) {
        cg.setStrokeColor(color.withAlphaComponent(trioInactiveAlpha).cgColor)
        cg.setLineWidth(trioLineWidth)
        cg.addArc(
            center: trioCenter,
            radius: trioRadius,
            startAngle: -CGFloat(StatusIconGeometry.bottomArcStart),
            endAngle: -CGFloat(StatusIconGeometry.bottomArcEnd),
            clockwise: false
        )
        cg.strokePath()
    }

    private static func strokeTrioBottomProgress(in cg: CGContext, progress: Double, color: NSColor) {
        let clamped = min(max(progress, 0), 1)
        guard clamped > 0.001 else { return }
        let start = StatusIconGeometry.bottomArcStart
        let end = start - (start - StatusIconGeometry.bottomArcEnd) * clamped
        cg.setStrokeColor(color.cgColor)
        cg.setLineWidth(trioLineWidth)
        cg.addArc(
            center: trioCenter,
            radius: trioRadius,
            startAngle: -CGFloat(start),
            endAngle: -CGFloat(end),
            clockwise: false
        )
        cg.strokePath()
    }

    private static func trioMainAngle(progress: Double) -> CGFloat {
        -CGFloat(StatusIconGeometry.mainArcStart + StatusIconGeometry.mainArcSweep * progress)
    }

    private static func drawTrioCenterSymbol(
        name: String,
        variable: Double?,
        tint: NSColor,
        in cg: CGContext
    ) {
        let config = NSImage.SymbolConfiguration(pointSize: 9, weight: .medium)
            .applying(.preferringMonochrome())
        let base: NSImage?
        if let variable,
           let symbol = NSImage(systemSymbolName: name, variableValue: variable, accessibilityDescription: nil) {
            base = symbol.withSymbolConfiguration(config)
        } else {
            base = NSImage(systemSymbolName: name, accessibilityDescription: nil)?
                .withSymbolConfiguration(config)
        }
        guard let symbol = base else { return }
        let tinted = symbol.withSymbolConfiguration(.init(paletteColors: [tint])) ?? symbol
        // Match StatusIconRenderer.symbolBox (~11.5×8.2 around ring center).
        let box = CGRect(
            x: trioCenter.x - 5.75,
            y: trioCenter.y - 4.1,
            width: 11.5,
            height: 8.2
        )
        let scale = min(box.width / tinted.size.width, box.height / tinted.size.height)
        let drawSize = CGSize(width: tinted.size.width * scale, height: tinted.size.height * scale)
        let rect = CGRect(
            x: box.midX - drawSize.width / 2,
            y: box.midY - drawSize.height / 2,
            width: drawSize.width,
            height: drawSize.height
        )
        cg.saveGState()
        tinted.draw(in: rect, from: .zero, operation: .sourceOver, fraction: 1)
        cg.restoreGState()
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
        return SystemMonitorStatusPalette.menuBar(tint, colorMode: mode, isText: false).cgColor
    }
}
