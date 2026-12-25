import AppKit
import ChorusCore
import SwiftUI

/// 設定頁「場景」分頁的精簡場景區塊。Release 也能建立與保存場景。
struct SceneSettingsSection: View {
    @Environment(AppState.self) private var appState
    @State private var name = ""
    @State private var arrangement: SceneCreation.ArrangementChoice = .none
    @State private var hideOthers = false
    @State private var primaryBundleID: String?
    @State private var displayChoice: SceneCreation.DisplayChoice = .primaryWindow
    @State private var hiddenBundleIDs: Set<String> = []
    @State private var apps: [SceneCreation.AppChoice] = []
    @State private var displays: [SceneCreation.DisplayOption] = []
    @State private var errorMessage: String?

    var body: some View {
        Section("場景") {
            TextField("場景名稱", text: $name)
            Picker("視窗排列", selection: $arrangement) {
                Text("不排列").tag(SceneCreation.ArrangementChoice.none)
                Text("自動").tag(SceneCreation.ArrangementChoice.auto)
                ForEach(WindowArrangement.allCases, id: \.self) { item in
                    Text(SceneCreation.title(for: item)).tag(SceneCreation.ArrangementChoice.arrangement(item))
                }
            }
            .onChange(of: arrangement) { _, next in
                if next != .none { hideOthers = false }
            }
            Picker("主 App", selection: $primaryBundleID) {
                Text("目前的視窗").tag(String?.none)
                ForEach(apps) { app in
                    Text(app.name).tag(Optional(app.bundleID))
                }
            }
            .disabled(arrangement == .none)
            Picker("螢幕", selection: $displayChoice) {
                Text("主視窗所在螢幕").tag(SceneCreation.DisplayChoice.primaryWindow)
                ForEach(displays) { display in
                    Text(display.title).tag(display.choice)
                }
            }
            .disabled(arrangement == .none)
            Toggle("隱藏其他 App", isOn: $hideOthers)
                .onChange(of: hideOthers) { _, enabled in
                    if enabled {
                        arrangement = .none
                        hiddenBundleIDs = []
                    }
                }
                .disabled(arrangement != .none)
            if !apps.isEmpty {
                Text("隱藏指定 App")
                    .font(.caption)
                    .foregroundStyle(.secondary)
                ForEach(apps) { app in
                    Toggle(app.name, isOn: hiddenBinding(app.bundleID))
                        .disabled(hideOthers)
                }
            }
            Text("多視窗排列與隱藏其他 App 不能同時選。排列會移動視窗，隱藏會把其他 App 收起來。")
                .font(.caption)
                .foregroundStyle(.secondary)
            Button("以目前狀態建立") { create() }
                .disabled(name.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty)
            if let errorMessage {
                Text(errorMessage)
                    .font(.caption)
                    .foregroundStyle(.orange)
            }

            if appState.sceneStore.scenes.isEmpty {
                Text("尚無場景。建立時會保存目前的亮度、音量與自動亮度，並可加上視窗排列或隱藏其他 App。")
                    .font(.caption)
                    .foregroundStyle(.secondary)
            } else {
                ForEach(appState.sceneStore.scenes) { scene in
                    DisclosureGroup {
                        ForEach(Array(scene.requests.enumerated()), id: \.offset) { _, request in
                            Text(SceneCreation.describe(request))
                                .font(.caption.monospaced())
                                .foregroundStyle(.secondary)
                        }
                    } label: {
                        HStack {
                            Text(scene.name)
                            Spacer()
                            Text("\(scene.requests.count) 個動作")
                                .font(.caption)
                                .foregroundStyle(.secondary)
                            Button("刪除", role: .destructive) {
                                appState.sceneStore.delete(id: scene.id)
                            }
                            .controlSize(.small)
                        }
                    }
                }
            }
            Text("`chorus scene <名稱>` 與 HTTP 觸發的是同一份。")
                .font(.caption)
                .foregroundStyle(.secondary)
        }
        .onAppear(perform: reloadChoices)
    }

    private func hiddenBinding(_ bundleID: String) -> Binding<Bool> {
        Binding(
            get: { hiddenBundleIDs.contains(bundleID) },
            set: { enabled in
                if enabled {
                    hiddenBundleIDs.insert(bundleID)
                } else {
                    hiddenBundleIDs.remove(bundleID)
                }
            }
        )
    }

    private func reloadChoices() {
        apps = SceneCreation.selectableApps(
            AppHider.systemApps(),
            ownBundleID: Bundle.main.bundleIdentifier
        )
        displays = SceneCreation.displayOptions(ScreenTopology.capture(generation: 0).screens) {
            CGDisplayIsBuiltin($0) != 0
        }
        if let primaryBundleID, !apps.contains(where: { $0.bundleID == primaryBundleID }) {
            self.primaryBundleID = nil
        }
        hiddenBundleIDs = hiddenBundleIDs.intersection(Set(apps.map(\.bundleID)))
    }

    private func create() {
        let trimmed = name.trimmingCharacters(in: .whitespacesAndNewlines)
        if let problem = SceneCreation.validationError(name: trimmed, existing: appState.sceneStore.scenes) {
            errorMessage = problem
            return
        }
        let hidden = hideOthers ? [] : apps.map(\.bundleID).filter { hiddenBundleIDs.contains($0) }
        if let problem = SceneCreation.selectionError(
            arrangement: arrangement,
            primaryBundleID: primaryBundleID,
            hiddenBundleIDs: hidden
        ) {
            errorMessage = problem
            return
        }
        let captured = appState.automation.captureCurrentScene(named: trimmed)
        let scene = SceneCreation.scene(
            named: trimmed,
            captured: captured,
            arrangement: arrangement,
            hideOthers: hideOthers,
            primaryBundleID: primaryBundleID,
            display: displayChoice.arrangeDisplay,
            hiddenBundleIDs: hidden
        )
        appState.sceneStore.save(scene)
        errorMessage = nil
        name = ""
        arrangement = .none
        hideOthers = false
        primaryBundleID = nil
        displayChoice = .primaryWindow
        hiddenBundleIDs = []
    }
}

/// 場景建立規則。設定頁與測試共用，失敗時不寫入。
enum SceneCreation {
    enum ArrangementChoice: Hashable {
        case none
        case auto
        case arrangement(WindowArrangement)
    }

    enum DisplayChoice: Hashable {
        case primaryWindow
        case builtin
        case uuid(String)

        var arrangeDisplay: WindowActionCoding.ArrangeDisplay? {
            switch self {
            case .primaryWindow: nil
            case .builtin: .builtin
            case .uuid(let uuid): .uuid(uuid)
            }
        }
    }

    struct AppChoice: Identifiable, Hashable {
        var bundleID: String
        var name: String
        var id: String { bundleID }
    }

    struct DisplayOption: Identifiable, Hashable {
        var choice: DisplayChoice
        var title: String
        var id: String {
            switch choice {
            case .primaryWindow: "primary"
            case .builtin: "builtin"
            case .uuid(let uuid): uuid
            }
        }
    }

    static func validationError(name: String, existing: [ControlScene]) -> String? {
        let trimmed = name.trimmingCharacters(in: .whitespacesAndNewlines)
        if trimmed.isEmpty { return String(localized: "名稱不能空白") }
        if existing.contains(where: { $0.matches(name: trimmed) }) {
            return String(localized: "已有同名場景，沒有覆寫")
        }
        return nil
    }

    /// 主 App 同時出現在隱藏清單時拒絕建立。
    static func selectionError(
        arrangement: ArrangementChoice,
        primaryBundleID: String?,
        hiddenBundleIDs: [String]
    ) -> String? {
        _ = arrangement
        guard let primaryBundleID, hiddenBundleIDs.contains(primaryBundleID) else { return nil }
        return String(localized: "主 App 不能同時隱藏")
    }

    /// 排列與隱藏其他 App 互斥。兩者都選時只保留排列，呼叫端在設定頁也會先互斥。
    /// 指定隱藏排在排列之前；沒選排列時不寫入主 App 與螢幕。
    static func scene(
        named name: String,
        captured: ControlScene,
        arrangement: ArrangementChoice,
        hideOthers: Bool,
        primaryBundleID: String? = nil,
        display: WindowActionCoding.ArrangeDisplay? = nil,
        hiddenBundleIDs: [String] = []
    ) -> ControlScene {
        var requests = captured.requests
        let listed = hideOthers ? [] : hiddenBundleIDs.filter { !$0.isEmpty }
        if !listed.isEmpty {
            requests.append(ControlRequest(
                verb: .perform,
                target: .system,
                value: WindowActionCoding.encode(.listed(listed)),
                action: .hideApps
            ))
        }
        switch arrangement {
        case .none:
            if hideOthers {
                requests.append(ControlRequest(
                    verb: .perform, target: .system, value: "others", action: .hideApps
                ))
            }
        case .auto:
            requests.append(arrangeRequest(layout: .auto, display: display, primaryBundleID: primaryBundleID))
        case .arrangement(let item):
            requests.append(arrangeRequest(
                layout: .arrangement(item), display: display, primaryBundleID: primaryBundleID
            ))
        }
        return ControlScene(name: name, requests: requests)
    }

    static func selectableApps(_ apps: [AppHider.App], ownBundleID: String?) -> [AppChoice] {
        var seen = Set<String>()
        return apps.compactMap { app in
            guard app.isRegular, let bundleID = app.bundleID, bundleID != ownBundleID else { return nil }
            guard bundleIDRoundTrips(bundleID), seen.insert(bundleID).inserted else { return nil }
            return AppChoice(bundleID: bundleID, name: app.name)
        }
        .sorted { $0.name.localizedStandardCompare($1.name) == .orderedAscending }
    }

    static func displayOptions(
        _ screens: [ScreenTopology.ScreenInfo],
        isBuiltin: (CGDirectDisplayID) -> Bool
    ) -> [DisplayOption] {
        screens.map { screen in
            if isBuiltin(screen.displayID) {
                return DisplayOption(choice: .builtin, title: String(localized: "內建顯示器"))
            }
            return DisplayOption(choice: .uuid(screen.displayUUID), title: screen.name)
        }
    }

    static func bundleIDRoundTrips(_ id: String) -> Bool {
        guard !id.isEmpty else { return false }
        guard let hidden = try? WindowActionCoding.parseHide(WindowActionCoding.encode(.listed([id]))),
              case .listed(let ids) = hidden, ids == [id]
        else { return false }
        let encoded = WindowActionCoding.encode(.init(layout: .auto, primary: .bundleID(id)))
        guard let parsed = try? WindowActionCoding.parseArrange(encoded),
              parsed.primary == .bundleID(id)
        else { return false }
        return true
    }

    static func describe(_ request: ControlRequest) -> String {
        let property = request.property?.rawValue ?? request.action?.rawValue ?? "?"
        let value = request.value.map { " \($0)" } ?? ""
        return "\(request.verb.rawValue) \(request.target.stringValue) \(property)\(value)"
    }

    static func title(for arrangement: WindowArrangement) -> String {
        WindowCommand.allCases.first { $0.arrangement == arrangement }?.title ?? arrangement.rawValue
    }

    private static func arrangeRequest(
        layout: WindowActionCoding.ArrangeLayout,
        display: WindowActionCoding.ArrangeDisplay?,
        primaryBundleID: String?
    ) -> ControlRequest {
        let primary = primaryBundleID.map { WindowActionCoding.ArrangePrimary.bundleID($0) }
        return ControlRequest(
            verb: .perform,
            target: .system,
            value: WindowActionCoding.encode(.init(layout: layout, display: display, primary: primary)),
            action: .arrangeWindows
        )
    }
}
