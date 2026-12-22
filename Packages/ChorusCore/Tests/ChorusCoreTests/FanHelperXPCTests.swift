import ChorusCore
import Testing

@Suite("Fan helper constants")
struct FanHelperXPCTests {
    @Test("Release and Debug fan helper names and requirements follow the PowerHelper pattern")
    func releaseDebugSelection() {
        #expect(FanHelperConstants.machServiceName(forRelease: true) == "com.hermes.Chorus.FanHelper")
        #expect(FanHelperConstants.machServiceName(forRelease: false) == "com.hermes.Chorus.debug.FanHelper")
        #expect(FanHelperConstants.daemonPlistName(forRelease: true) == "com.hermes.Chorus.FanHelper.plist")
        #expect(FanHelperConstants.daemonPlistName(forRelease: false) == "com.hermes.Chorus.debug.FanHelper.plist")
        #expect(
            FanHelperConstants.recoveryDirectory(forRelease: true)
                == "/Library/Application Support/com.hermes.Chorus.FanHelper"
        )
        #expect(
            FanHelperConstants.recoveryDirectory(forRelease: false)
                == "/Library/Application Support/com.hermes.Chorus.debug.FanHelper"
        )

        #expect(!FanHelperConstants.machServiceName(forRelease: true).contains(".debug."))
        #expect(!FanHelperConstants.daemonPlistName(forRelease: true).contains(".debug."))
        #expect(!FanHelperConstants.recoveryDirectory(forRelease: true).contains(".debug."))

        for requirement in [
            FanHelperConstants.clientRequirement(forRelease: false),
            FanHelperConstants.clientRequirement(forRelease: true),
            FanHelperConstants.helperRequirement(forRelease: false),
            FanHelperConstants.helperRequirement(forRelease: true),
        ] {
            #expect(requirement.contains("2ENEDJHX95"))
            #expect(FanHelperConstants.validateRequirementSyntax(requirement))
        }

        let releaseClient = FanHelperConstants.clientRequirement(forRelease: true)
        let releaseHelper = FanHelperConstants.helperRequirement(forRelease: true)
        #expect(releaseClient.contains(#"identifier "com.hermes.Chorus""#))
        #expect(releaseHelper.contains(#"identifier "com.hermes.Chorus.FanHelper""#))
        #expect(!releaseClient.contains(".debug."))
        #expect(!releaseHelper.contains(".debug."))
        for requirement in [releaseClient, releaseHelper] {
            #expect(requirement.contains("certificate leaf[field.1.2.840.113635.100.6.1.13] /* exists */"))
            #expect(requirement.contains(#"!(entitlement["com.apple.security.get-task-allow"] exists)"#))
        }

        #expect(FanHelperConstants.clientRequirement(forRelease: false).contains(#"identifier "com.hermes.Chorus.debug""#))
        #expect(
            FanHelperConstants.helperRequirement(forRelease: false)
                .contains(#"identifier "com.hermes.Chorus.debug.FanHelper""#)
        )
        #expect(!FanHelperConstants.clientRequirement(forRelease: false).contains("1.2.840.113635.100.6.1.13"))
        #expect(!FanHelperConstants.helperRequirement(forRelease: false).contains("get-task-allow"))

        #expect(FanHelperConstants.leaseSeconds == 15)
        #expect(FanHelperConstants.stageSeconds == 60)
    }
}
