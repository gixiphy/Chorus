import CoreAudio
import Foundation
import Testing
@testable import Chorus

/// X1：fake registry 的 `ownProcessObjectID` 不得打真 HAL
/// （`kAudioHardwarePropertyTranslatePIDToProcessObject`）。
///
/// 刻意不建 TapEngine、不呼叫 `beginProbe`／`start`／`setEnabled`／
/// `retryPermission`、也不呼叫 `refresh()`——那些會碰真的音訊子系統。
@MainActor
@Suite("AudioProcessRegistry fake HAL")
struct AudioProcessRegistryFakeHALTests {
    @Test("injectFake 後 ownProcessObjectID 回 nil 且不呼叫 translate")
    func ownProcessObjectIDSkipsHALWhenFake() {
        let registry = AudioProcessRegistry()
        registry.injectFake([
            .init(
                objectID: 1001,
                pid: 2001,
                bundleID: "com.example.fake",
                name: "Fake",
                isAudible: false
            ),
        ])
        #expect(registry.isFake)
        let before = registry.translateCallCount
        #expect(registry.ownProcessObjectID == nil)
        #expect(registry.translateCallCount == before)
        // 重複讀也不得觸發 HAL
        #expect(registry.ownProcessObjectID == nil)
        #expect(registry.translateCallCount == before)
    }
}
