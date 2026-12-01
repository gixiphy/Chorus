import Foundation
import Testing
@testable import MenuBarTidyKit

@Suite("InstallLocation")
struct InstallLocationTests {
    @Test func outsideApplicationsFails() {
        #expect(
            InstallLocation.problem(
                bundlePath: "/Users/me/Downloads/Chorus.app",
                resolvedPath: "/Users/me/Downloads/Chorus.app"
            ) == .outsideApplications
        )
    }

    @Test func translocationFails() {
        let path = "/private/var/folders/xx/AppTranslocation/ABC/d/Chorus.app"
        #expect(InstallLocation.isTranslocated(path))
        #expect(
            InstallLocation.problem(bundlePath: path, resolvedPath: path) == .outsideApplications
        )
    }

    @Test func otherLaunchServicesCopyFails() {
        #expect(
            InstallLocation.problem(
                bundlePath: "/Applications/Chorus.app",
                resolvedPath: "/Applications/Chorus copy.app"
            ) == .otherCopy("/Applications/Chorus copy.app")
        )
        #expect(
            InstallLocation.problem(
                bundlePath: "/Applications/Chorus.app",
                resolvedPath: nil
            ) == .otherCopy(nil)
        )
    }

    @Test func trashIsLeftover() {
        #expect(InstallLocation.isLeftover("/Users/me/.Trash/Chorus.app"))
    }

    @Test func matchingApplicationsPasses() {
        #expect(
            InstallLocation.problem(
                bundlePath: "/Applications/Chorus.app",
                resolvedPath: "/Applications/Chorus.app"
            ) == nil
        )
    }
}
