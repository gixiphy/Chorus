import AppKit
import ChorusCore

@MainActor
enum MenuBarMonthIconRenderer {
    static func image(
        month: Int,
        style: MenuBarMonthIconStyle,
        pointHeight: CGFloat = 16
    ) -> NSImage {
        let clamped = min(12, max(1, month))
        let digit = "\(clamped)"
        let size: NSSize
        switch style {
        case .textOnly:
            let font = NSFont.systemFont(ofSize: pointHeight * 0.85, weight: .bold)
            let width = (digit as NSString).size(withAttributes: [.font: font]).width
            size = NSSize(width: ceil(width) + 2, height: pointHeight)
        case .calendarPage, .outline, .filledRounded, .filledCircle:
            size = NSSize(width: pointHeight, height: pointHeight)
        }
        // Paint once. A drawing-handler NSImage is executed again inside every
        // status-item replicant snapshot and re-dirties the button.
        let scale: CGFloat = 2
        let pixelsWide = max(1, Int((size.width * scale).rounded()))
        let pixelsHigh = max(1, Int((size.height * scale).rounded()))
        let image = NSImage(size: size)
        if let rep = NSBitmapImageRep(
            bitmapDataPlanes: nil,
            pixelsWide: pixelsWide,
            pixelsHigh: pixelsHigh,
            bitsPerSample: 8,
            samplesPerPixel: 4,
            hasAlpha: true,
            isPlanar: false,
            colorSpaceName: .deviceRGB,
            bytesPerRow: 0,
            bitsPerPixel: 0
        ) {
            rep.size = size
            NSGraphicsContext.saveGraphicsState()
            if let context = NSGraphicsContext(bitmapImageRep: rep) {
                NSGraphicsContext.current = context
                draw(month: clamped, style: style, in: NSRect(origin: .zero, size: size))
            }
            NSGraphicsContext.restoreGraphicsState()
            image.addRepresentation(rep)
        }
        image.isTemplate = style != .calendarPage
        image.accessibilityDescription = "\(clamped) 月"
        return image
    }

    private static func draw(month: Int, style: MenuBarMonthIconStyle, in rect: NSRect) {
        let digit = "\(month)"
        switch style {
        case .calendarPage:
            let headerHeight = rect.height * 0.28
            let header = NSRect(x: rect.minX, y: rect.maxY - headerHeight, width: rect.width, height: headerHeight)
            let body = NSRect(x: rect.minX, y: rect.minY, width: rect.width, height: rect.height - headerHeight)
            NSColor.systemRed.setFill()
            NSBezierPath(roundedRect: header, xRadius: 2, yRadius: 2).fill()
            NSColor.white.setFill()
            NSBezierPath(roundedRect: body, xRadius: 2, yRadius: 2).fill()
            // Cover the seam so the page reads as one rounded square.
            NSColor.white.setFill()
            NSRect(x: rect.minX, y: body.maxY - 1, width: rect.width, height: 2).fill()
            NSColor.systemRed.setFill()
            NSRect(x: rect.minX, y: body.maxY - 1, width: rect.width, height: 1).fill()
            drawDigit(digit, in: body, color: .black, weight: .bold)

        case .outline:
            let inset = rect.insetBy(dx: 0.5, dy: 0.5)
            NSColor.labelColor.setStroke()
            let path = NSBezierPath(roundedRect: inset, xRadius: 3, yRadius: 3)
            path.lineWidth = 1
            path.stroke()
            drawDigit(digit, in: rect, color: .labelColor, weight: .semibold)

        case .filledRounded:
            // Filled rounded square with true alpha knockout digits (same punch as filledCircle).
            NSColor.black.setFill()
            NSBezierPath(roundedRect: rect, xRadius: 3, yRadius: 3).fill()
            knockoutDigit(digit, in: rect, weight: .bold)

        case .textOnly:
            drawDigit(digit, in: rect, color: .labelColor, weight: .bold)

        case .filledCircle:
            // Scheme A: solid disc + destinationOut digit so the menu bar shows through.
            NSColor.black.setFill()
            NSBezierPath(ovalIn: rect.insetBy(dx: 0.5, dy: 0.5)).fill()
            knockoutDigit(digit, in: rect, weight: .bold)
        }
    }

    private static func drawDigit(
        _ digit: String,
        in rect: NSRect,
        color: NSColor,
        weight: NSFont.Weight
    ) {
        let attributes = digitAttributes(digit, in: rect, color: color, weight: weight)
        let size = (digit as NSString).size(withAttributes: attributes)
        let origin = NSPoint(
            x: rect.midX - size.width / 2,
            y: rect.midY - size.height / 2
        )
        (digit as NSString).draw(at: origin, withAttributes: attributes)
    }

    /// Punches the digit out of the already-filled shape so the menu-bar
    /// background shows through on both light and dark appearances.
    private static func knockoutDigit(
        _ digit: String,
        in rect: NSRect,
        weight: NSFont.Weight
    ) {
        let attributes = digitAttributes(digit, in: rect, color: .black, weight: weight)
        let size = (digit as NSString).size(withAttributes: attributes)
        let origin = NSPoint(
            x: rect.midX - size.width / 2,
            y: rect.midY - size.height / 2
        )
        NSGraphicsContext.current?.saveGraphicsState()
        NSGraphicsContext.current?.cgContext.setBlendMode(.destinationOut)
        (digit as NSString).draw(at: origin, withAttributes: attributes)
        NSGraphicsContext.current?.restoreGraphicsState()
    }

    private static func digitAttributes(
        _ digit: String,
        in rect: NSRect,
        color: NSColor,
        weight: NSFont.Weight
    ) -> [NSAttributedString.Key: Any] {
        let fontSize: CGFloat = digit.count >= 2 ? rect.height * 0.55 : rect.height * 0.62
        let font = NSFont.systemFont(ofSize: fontSize, weight: weight)
        return [
            .font: font,
            .foregroundColor: color,
        ]
    }
}
