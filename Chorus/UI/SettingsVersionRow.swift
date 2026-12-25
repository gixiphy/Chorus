import ChorusCore
import SwiftUI

/// Settings「版本」row. Reads CFBundleShortVersionString / CFBundleVersion / ChorusBuildTag.
struct SettingsVersionRow: View {
    let bundle: Bundle

    static func buildTag(for bundle: Bundle) -> String? {
        let raw = (bundle.infoDictionary?["ChorusBuildTag"] as? String)?
            .trimmingCharacters(in: .whitespacesAndNewlines) ?? ""
        return raw.isEmpty ? nil : raw
    }

    static func displayText(for bundle: Bundle) -> String {
        let short = bundle.infoDictionary?["CFBundleShortVersionString"] as? String ?? "?"
        let build = bundle.infoDictionary?["CFBundleVersion"] as? String ?? "?"
        return AppVersionDisplay.string(short: short, build: build, tag: buildTag(for: bundle))
    }

    var body: some View {
        LabeledContent("版本") {
            SettingsVersionValueTextField(
                value: Self.displayText(for: bundle),
                usesVerbatim: Self.buildTag(for: bundle) != nil
            )
            .frame(maxWidth: .infinity, alignment: .trailing)
            .foregroundStyle(.secondary)
            .textSelection(.enabled)
        }
    }
}

/// Formal `NSTextField` so AX / stringValue locks match other settings probes.
private struct SettingsVersionValueTextField: NSViewRepresentable {
    var value: String
    var usesVerbatim: Bool

    func makeNSView(context: Context) -> NSTextField {
        let field = NSTextField(labelWithString: value)
        field.isEditable = false
        field.isSelectable = true
        field.isBordered = false
        field.drawsBackground = false
        field.font = NSFont.systemFont(ofSize: NSFont.systemFontSize)
        field.textColor = .secondaryLabelColor
        field.alignment = .right
        field.setContentHuggingPriority(.defaultLow, for: .horizontal)
        field.setAccessibilityIdentifier("settings-version-value")
        field.lineBreakMode = .byTruncatingTail
        field.maximumNumberOfLines = 1
        return field
    }

    func updateNSView(_ field: NSTextField, context: Context) {
        if field.stringValue != value {
            field.stringValue = value
        }
        field.setAccessibilityIdentifier("settings-version-value")
        field.textColor = .secondaryLabelColor
        _ = usesVerbatim
    }
}
