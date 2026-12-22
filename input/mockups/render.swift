import AppKit

struct Palette {
    var canvas: NSColor
    var card: NSColor
    var text: NSColor
    var secondary: NSColor
    var line: NSColor
    var accent: NSColor
    var trackOff: NSColor
    var danger: NSColor

    static func make(dark: Bool) -> Palette {
        if dark {
            return Palette(
                canvas: NSColor(srgbRed: 0.11, green: 0.11, blue: 0.12, alpha: 1),
                card: NSColor(srgbRed: 0.17, green: 0.17, blue: 0.18, alpha: 1),
                text: NSColor(srgbRed: 0.93, green: 0.93, blue: 0.94, alpha: 1),
                secondary: NSColor(srgbRed: 0.68, green: 0.68, blue: 0.70, alpha: 1),
                line: NSColor(srgbRed: 1, green: 1, blue: 1, alpha: 0.08),
                accent: NSColor(srgbRed: 0.04, green: 0.52, blue: 1, alpha: 1),
                trackOff: NSColor(srgbRed: 0.32, green: 0.32, blue: 0.34, alpha: 1),
                danger: NSColor(srgbRed: 1, green: 0.42, blue: 0.38, alpha: 1)
            )
        }
        return Palette(
            canvas: NSColor(srgbRed: 0.95, green: 0.95, blue: 0.96, alpha: 1),
            card: .white,
            text: NSColor(srgbRed: 0.11, green: 0.11, blue: 0.12, alpha: 1),
            secondary: NSColor(srgbRed: 0.38, green: 0.38, blue: 0.40, alpha: 1),
            line: NSColor(srgbRed: 0, green: 0, blue: 0, alpha: 0.08),
            accent: NSColor(srgbRed: 0, green: 0.48, blue: 1, alpha: 1),
            trackOff: NSColor(srgbRed: 0.86, green: 0.86, blue: 0.88, alpha: 1),
            danger: NSColor(srgbRed: 0.82, green: 0.18, blue: 0.16, alpha: 1)
        )
    }
}

struct Field {
    var label: String
    var value: String
}

struct Card {
    var title: String
    var status: String
    var on: Bool
    var enabled: Bool
    var fields: [Field]
    var note: String
    var action: String?
}

func font(_ size: CGFloat, bold: Bool = false) -> NSFont {
    let weight: NSFont.Weight = bold ? .semibold : .regular
    return NSFont.systemFont(ofSize: size, weight: weight)
}

func draw(_ string: String, in rect: CGRect, font: NSFont, color: NSColor, align: NSTextAlignment = .left) {
    let style = NSMutableParagraphStyle()
    style.alignment = align
    style.lineBreakMode = .byWordWrapping
    let attrs: [NSAttributedString.Key: Any] = [
        .font: font,
        .foregroundColor: color,
        .paragraphStyle: style,
    ]
    string.draw(with: rect, options: [.usesLineFragmentOrigin], attributes: attrs)
}

func drawToggle(on: Bool, enabled: Bool, at origin: CGPoint, palette: Palette) {
    let track = CGRect(x: origin.x, y: origin.y, width: 38, height: 22)
    let path = NSBezierPath(roundedRect: track, xRadius: 11, yRadius: 11)
    let fill = !enabled ? palette.trackOff : (on ? palette.accent : palette.trackOff)
    fill.setFill()
    path.fill()
    let knobX = on && enabled ? track.maxX - 20 : track.minX + 2
    let knob = CGRect(x: knobX, y: track.minY + 2, width: 18, height: 18)
    NSColor.white.withAlphaComponent(enabled ? 1 : 0.7).setFill()
    NSBezierPath(ovalIn: knob).fill()
}

func cardHeight(_ card: Card) -> CGFloat {
    var height: CGFloat = 18 + 22 + 8 + 36
    if !card.fields.isEmpty { height += CGFloat(card.fields.count) * 28 + 8 }
    height += 36
    if card.action != nil { height += 32 }
    return height + 16
}

func drawCard(_ card: Card, in rect: CGRect, palette: Palette) {
    palette.card.setFill()
    NSBezierPath(roundedRect: rect, xRadius: 12, yRadius: 12).fill()
    palette.line.setStroke()
    let border = NSBezierPath(roundedRect: rect.insetBy(dx: 0.5, dy: 0.5), xRadius: 12, yRadius: 12)
    border.lineWidth = 1
    border.stroke()

    var y = rect.minY + 16
    draw(card.title, in: CGRect(x: rect.minX + 16, y: y, width: rect.width - 32, height: 20), font: font(13, bold: true), color: palette.text)
    y += 26
    drawToggle(on: card.on, enabled: card.enabled, at: CGPoint(x: rect.minX + 16, y: y), palette: palette)
    let switchLabel = card.enabled ? (card.on ? "開" : "關") : "停用"
    draw(switchLabel, in: CGRect(x: rect.minX + 62, y: y + 2, width: 40, height: 18), font: font(12, bold: true), color: card.enabled ? palette.text : palette.secondary)
    draw("自動加強散熱", in: CGRect(x: rect.minX + 104, y: y + 2, width: 160, height: 18), font: font(13), color: card.enabled ? palette.text : palette.secondary)
    y += 32
    draw(card.status, in: CGRect(x: rect.minX + 16, y: y, width: rect.width - 32, height: 36), font: font(12), color: palette.secondary)
    y += 40
    if !card.fields.isEmpty {
        for field in card.fields {
            draw(field.label, in: CGRect(x: rect.minX + 16, y: y, width: 180, height: 22), font: font(13), color: palette.text)
            draw(field.value, in: CGRect(x: rect.maxX - 150, y: y, width: 134, height: 22), font: font(13), color: palette.secondary, align: .right)
            y += 28
        }
        y += 4
    }
    draw(card.note, in: CGRect(x: rect.minX + 16, y: y, width: rect.width - 32, height: 34), font: font(11), color: palette.secondary)
    if let action = card.action {
        y += 36
        let button = CGRect(x: rect.minX + 16, y: y, width: 148, height: 26)
        palette.line.setFill()
        NSBezierPath(roundedRect: button, xRadius: 6, yRadius: 6).fill()
        draw(action, in: button.insetBy(dx: 8, dy: 4), font: font(12, bold: true), color: palette.text, align: .center)
    }
}

let fields = [
    Field(label: "高溫度數", value: "85°C"),
    Field(label: "高溫秒數", value: "30 秒"),
    Field(label: "負載百分比", value: "80%"),
    Field(label: "負載秒數", value: "60 秒"),
]
let fixedNote = "先拉到可用範圍 60%，過 60 秒仍高溫再升到 85%。沒有 100%。這兩段不能調。"

func settingsCards() -> [[Card]] {
    [
        [
            Card(title: "關閉", status: "風扇由 macOS 管理", on: false, enabled: true, fields: fields, note: fixedNote, action: nil),
            Card(title: "監測中", status: "風扇由 macOS 管理 · 監測中", on: true, enabled: true, fields: fields, note: fixedNote, action: nil),
            Card(title: "接管中", status: "Chorus 正在加強散熱 · 因高溫 88°C · 3,900 rpm", on: true, enabled: true, fields: fields, note: fixedNote, action: "立即交還系統"),
        ],
        [
            Card(title: "等待允許", status: "需要在「系統設定」允許輔助程序", on: true, enabled: true, fields: [], note: "輔助程序尚未允許，不會接管。", action: nil),
            Card(title: "熱壓力過高", status: "系統過熱，風扇已交還 macOS", on: true, enabled: true, fields: [], note: "交還已確認後才顯示這句。", action: nil),
            Card(title: "異常", status: "已停止控制風扇 · 讀不到溫度 · 重試", on: true, enabled: true, fields: [], note: "原因用文字寫出，不只靠顏色。", action: "重試"),
            Card(title: "交還失敗", status: "尚未確認風扇已交還 macOS · 正在重試", on: true, enabled: true, fields: [], note: "未確認前不取消輔助程序。", action: nil),
            Card(title: "上次未確認", status: "上次的風扇設定尚未確認還原，暫停自動接管 · 重新檢查", on: false, enabled: true, fields: [], note: "有未確認紀錄時，不顯示「風扇由 macOS 管理」。", action: "重新檢查"),
        ],
        [
            Card(title: "檢查中", status: "正在檢查這台 Mac", on: false, enabled: false, fields: [], note: "結果出來前，開關停用。", action: nil),
            Card(title: "無風扇", status: "這台 Mac 沒有風扇", on: false, enabled: false, fields: [], note: "只有風扇數為 0，或明確沒有該鍵，才顯示這句。", action: nil),
            Card(title: "不支援", status: "尚未支援這台 Mac", on: false, enabled: false, fields: [], note: "機型不在支援清單。開關停用，不能從別的地方打開。", action: nil),
            Card(title: "讀取失敗", status: "暫時讀不到風扇資訊 · 重試", on: false, enabled: false, fields: [], note: "讀取失敗不能說成沒有風扇。", action: "重試"),
        ],
    ]
}

struct PanelState {
    var title: String
    var line: String
}

func drawPanel(_ state: PanelState, in rect: CGRect, palette: Palette) {
    palette.card.setFill()
    NSBezierPath(roundedRect: rect, xRadius: 14, yRadius: 14).fill()
    var y = rect.minY + 14
    draw("系統狀態", in: CGRect(x: rect.minX + 16, y: y, width: 200, height: 18), font: font(12, bold: true), color: palette.secondary)
    y += 28
    draw("CPU", in: CGRect(x: rect.minX + 16, y: y, width: 80, height: 18), font: font(13), color: palette.text)
    draw("22%", in: CGRect(x: rect.maxX - 80, y: y, width: 64, height: 18), font: font(13), color: palette.secondary, align: .right)
    y += 26
    draw("GPU", in: CGRect(x: rect.minX + 16, y: y, width: 80, height: 18), font: font(13), color: palette.text)
    draw("18%", in: CGRect(x: rect.maxX - 80, y: y, width: 64, height: 18), font: font(13), color: palette.secondary, align: .right)
    y += 30
    draw("溫度", in: CGRect(x: rect.minX + 16, y: y, width: 80, height: 18), font: font(13, bold: true), color: palette.text)
    draw("正常 · 最高 88°C", in: CGRect(x: rect.minX + 90, y: y, width: rect.width - 106, height: 18), font: font(12), color: palette.secondary, align: .right)
    y += 24
    palette.line.setFill()
    CGRect(x: rect.minX + 16, y: y, width: rect.width - 32, height: 1).fill()
    y += 12
    draw("熱狀態", in: CGRect(x: rect.minX + 16, y: y, width: 80, height: 18), font: font(12), color: palette.secondary)
    draw("正常", in: CGRect(x: rect.maxX - 80, y: y, width: 64, height: 18), font: font(12), color: palette.text, align: .right)
    y += 22
    draw("TC0P", in: CGRect(x: rect.minX + 16, y: y, width: 80, height: 18), font: font(12), color: palette.secondary)
    draw("88°C", in: CGRect(x: rect.maxX - 80, y: y, width: 64, height: 18), font: font(12), color: palette.text, align: .right)
    y += 22
    draw("風扇 1", in: CGRect(x: rect.minX + 16, y: y, width: 80, height: 18), font: font(12), color: palette.secondary)
    draw("3,900 rpm", in: CGRect(x: rect.maxX - 110, y: y, width: 94, height: 18), font: font(12), color: palette.text, align: .right)
    y += 28
    draw(state.title, in: CGRect(x: rect.minX + 16, y: y, width: rect.width - 32, height: 16), font: font(11, bold: true), color: palette.accent)
    y += 18
    draw(state.line, in: CGRect(x: rect.minX + 16, y: y, width: rect.width - 32, height: 48), font: font(12), color: palette.text)
}

func render(width: CGFloat, height: CGFloat, _ body: @escaping () -> Void) -> NSImage {
    let image = NSImage(size: NSSize(width: width, height: height), flipped: true) { _ in
        body()
        return true
    }
    return image
}

func writePNG(_ image: NSImage, to url: URL) throws {
    guard let tiff = image.tiffRepresentation, let rep = NSBitmapImageRep(data: tiff),
          let png = rep.representation(using: .png, properties: [:]) else {
        throw NSError(domain: "mockup", code: 1)
    }
    try png.write(to: url)
}

let dir = URL(fileURLWithPath: CommandLine.arguments[1])
let groups = settingsCards()
let groupNames = [
    "01-settings-off-watching-active",
    "02-settings-waiting-thermal-fault",
    "03-settings-disabled",
]
let captions = [
    "設定區塊：關閉、監測中、接管中。四個可調欄位。",
    "設定區塊：等待允許、熱壓力過高、異常、交還失敗、上次未確認。",
    "設定區塊：檢查中、無風扇、不支援、讀取失敗。開關為停用。",
]

for (index, cards) in groups.enumerated() {
    let height = 72 + cards.reduce(CGFloat(0)) { $0 + cardHeight($1) + 16 }
    for (dark, suffix) in [(true, "dark"), (false, "light")] {
        let palette = Palette.make(dark: dark)
        let image = render(width: 760, height: height) {
            palette.canvas.setFill()
            NSRect(x: 0, y: 0, width: 760, height: height).fill()
            draw("示意圖 · 尚未實作介面", in: CGRect(x: 24, y: 16, width: 700, height: 18), font: font(12, bold: true), color: palette.secondary)
            draw(captions[index], in: CGRect(x: 24, y: 36, width: 700, height: 18), font: font(12), color: palette.text)
            var y: CGFloat = 64
            for card in cards {
                let h = cardHeight(card)
                drawCard(card, in: CGRect(x: 24, y: y, width: 712, height: h), palette: palette)
                y += h + 16
            }
        }
        try writePNG(image, to: dir.appendingPathComponent("\(groupNames[index])-\(suffix).png"))
    }
}

let panels = [
    PanelState(title: "計時中", line: "溫度偏高，已持續 20／30 秒"),
    PanelState(title: "接管中", line: "Chorus 正在加強散熱 · 因高溫 88°C · 3,900 rpm"),
    PanelState(title: "交還失敗", line: "尚未確認風扇已交還 macOS · 正在重試"),
]
for (dark, suffix) in [(true, "dark"), (false, "light")] {
    let palette = Palette.make(dark: dark)
    let image = render(width: 1080, height: 420) {
        palette.canvas.setFill()
        NSRect(x: 0, y: 0, width: 1080, height: 420).fill()
        draw("示意圖 · 尚未實作介面", in: CGRect(x: 24, y: 16, width: 1000, height: 18), font: font(12, bold: true), color: palette.secondary)
        draw("面板「溫度」模組：計時中、接管中、交還失敗。狀態用文字，不只有顏色。", in: CGRect(x: 24, y: 36, width: 1000, height: 18), font: font(12), color: palette.text)
        for (index, panel) in panels.enumerated() {
            let x = 24 + CGFloat(index) * 348
            drawPanel(panel, in: CGRect(x: x, y: 68, width: 332, height: 320), palette: palette)
        }
    }
    try writePNG(image, to: dir.appendingPathComponent("04-panel-temperature-\(suffix).png"))
}

print("wrote mockups")
