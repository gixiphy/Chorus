import ChorusCore
import SwiftUI

/// 設定頁「一般」分頁的精簡場景區塊。Release 也能建立與保存場景。
struct SceneSettingsSection: View {
    @Environment(AppState.self) private var appState
    @State private var name = ""
    @State private var arrangement: SceneCreation.ArrangementChoice = .none
    @State private var hideOthers = false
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
            Toggle("隱藏其他 App", isOn: $hideOthers)
                .onChange(of: hideOthers) { _, enabled in
                    if enabled { arrangement = .none }
                }
                .disabled(arrangement != .none)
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
    }

    private func create() {
        let trimmed = name.trimmingCharacters(in: .whitespacesAndNewlines)
        if let problem = SceneCreation.validationError(name: trimmed, existing: appState.sceneStore.scenes) {
            errorMessage = problem
            return
        }
        let captured = appState.automation.captureCurrentScene(named: trimmed)
        let scene = SceneCreation.scene(
            named: trimmed,
            captured: captured,
            arrangement: arrangement,
            hideOthers: hideOthers
        )
        appState.sceneStore.save(scene)
        errorMessage = nil
        name = ""
        arrangement = .none
        hideOthers = false
    }
}

/// 場景建立規則。設定頁與測試共用，失敗時不寫入。
enum SceneCreation {
    enum ArrangementChoice: Hashable {
        case none
        case auto
        case arrangement(WindowArrangement)
    }

    static func validationError(name: String, existing: [ControlScene]) -> String? {
        let trimmed = name.trimmingCharacters(in: .whitespacesAndNewlines)
        if trimmed.isEmpty { return "名稱不能空白" }
        if existing.contains(where: { $0.matches(name: trimmed) }) {
            return "已有同名場景，沒有覆寫"
        }
        return nil
    }

    /// 排列與隱藏互斥。兩者都選時只保留排列，呼叫端在設定頁也會先互斥。
    static func scene(
        named name: String,
        captured: ControlScene,
        arrangement: ArrangementChoice,
        hideOthers: Bool
    ) -> ControlScene {
        var requests = captured.requests
        switch arrangement {
        case .none:
            if hideOthers {
                requests.append(ControlRequest(
                    verb: .perform, target: .system, value: "others", action: .hideApps
                ))
            }
        case .auto:
            requests.append(ControlRequest(
                verb: .perform, target: .system, value: "auto", action: .arrangeWindows
            ))
        case .arrangement(let item):
            requests.append(ControlRequest(
                verb: .perform, target: .system, value: item.rawValue, action: .arrangeWindows
            ))
        }
        return ControlScene(name: name, requests: requests)
    }

    static func describe(_ request: ControlRequest) -> String {
        let property = request.property?.rawValue ?? request.action?.rawValue ?? "?"
        let value = request.value.map { " \($0)" } ?? ""
        return "\(request.verb.rawValue) \(request.target.stringValue) \(property)\(value)"
    }

    static func title(for arrangement: WindowArrangement) -> String {
        switch arrangement {
        case .leftRight: "左右並排"
        case .mainLeft: "左主右輔"
        case .mainRight: "右主左輔"
        case .threeColumns: "三欄"
        case .quarters: "四分"
        case .centerStage: "中央"
        case .fourColumns: "四欄"
        case .widePrimary: "寬主欄"
        case .widePrimaryMirrored: "寬主欄（鏡像）"
        case .quarterSide: "四分側欄"
        case .quarterSideMirrored: "四分側欄（鏡像）"
        case .primaryStack: "主欄堆疊"
        case .primaryStackMirrored: "主欄堆疊（鏡像）"
        }
    }
}
