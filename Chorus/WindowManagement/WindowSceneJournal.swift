import ChorusCore
import Foundation

/// 限時場景期間的視窗與隱藏 App 日誌。只存在記憶體，重啟後找不到。
@MainActor
final class WindowSceneJournal {
    struct WindowRecord {
        var token: String
        var appName: String
        /// 場景第一次處理這個視窗時的位置。
        var sceneStartFrame: LayoutRect
        var displayUUID: String
        /// 最後一次讀回；nil 且 `positionUnknown` 代表讀不到。
        var lastReadBack: LayoutRect?
        var positionUnknown: Bool
        var entryBeforeScene: RestoreStore.Entry?
        var groupBeforeScene: RestoreGroup?
    }

    struct HiddenApp: Equatable {
        var pid: pid_t
        var name: String
    }

    let id: UUID
    var isRecording = true
    private(set) var windows: [String: WindowRecord] = [:]
    private(set) var hiddenApps: [HiddenApp] = []

    init(id: UUID = UUID()) {
        self.id = id
    }

    func noteWindow(
        token: String,
        appName: String,
        frame: LayoutRect,
        displayUUID: String,
        entryBeforeScene: RestoreStore.Entry?,
        groupBeforeScene: RestoreGroup?
    ) {
        guard isRecording, windows[token] == nil else { return }
        windows[token] = WindowRecord(
            token: token,
            appName: appName,
            sceneStartFrame: frame,
            displayUUID: displayUUID,
            lastReadBack: frame,
            positionUnknown: false,
            entryBeforeScene: entryBeforeScene,
            groupBeforeScene: groupBeforeScene
        )
    }

    func noteReadBack(token: String, frame: LayoutRect?) {
        guard isRecording, var record = windows[token] else { return }
        if let frame {
            record.lastReadBack = frame
            record.positionUnknown = false
        } else {
            record.positionUnknown = true
        }
        windows[token] = record
    }

    func noteHidden(pid: pid_t, name: String) {
        guard isRecording else { return }
        guard !hiddenApps.contains(where: { $0.pid == pid }) else { return }
        hiddenApps.append(HiddenApp(pid: pid, name: name))
    }
}
