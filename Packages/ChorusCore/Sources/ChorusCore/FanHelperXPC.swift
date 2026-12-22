import Foundation
import Security

/// Independent fan helper. Release and Debug use separate identifiers, following PowerHelper.
public enum FanHelperConstants {
    public static let machServiceName = "com.hermes.Chorus.FanHelper"
    public static let daemonPlistName = "com.hermes.Chorus.FanHelper.plist"
    public static let executableName = "ChorusFanHelper"
    public static let teamID = "2ENEDJHX95"
    public static let recoveryDirectory = "/Library/Application Support/com.hermes.Chorus.FanHelper"

    /// Debug build uses its own identifiers, separate from the Release helper.
    public static let debugMachServiceName = "com.hermes.Chorus.debug.FanHelper"
    public static let debugDaemonPlistName = "com.hermes.Chorus.debug.FanHelper.plist"
    public static let debugRecoveryDirectory = "/Library/Application Support/com.hermes.Chorus.debug.FanHelper"

    public static func machServiceName(forRelease: Bool) -> String {
        forRelease ? machServiceName : debugMachServiceName
    }

    public static func daemonPlistName(forRelease: Bool) -> String {
        forRelease ? daemonPlistName : debugDaemonPlistName
    }

    public static func recoveryDirectory(forRelease: Bool) -> String {
        forRelease ? recoveryDirectory : debugRecoveryDirectory
    }

    public static let leaseSeconds: Double = 15
    public static let stageSeconds: Double = 60
    public static let observationSeconds: Double = 5

    /// Helper verifies the Debug app.
    public static let debugClientRequirement =
        #"identifier "com.hermes.Chorus.debug" and anchor apple generic and certificate leaf[subject.OU] = "2ENEDJHX95""#

    /// Release helper verifies the caller: Developer ID Application only, excluding get-task-allow.
    /// OID 1.2.840.113635.100.6.1.13 = Developer ID Application.
    public static let releaseClientRequirement =
        #"identifier "com.hermes.Chorus" and anchor apple generic and certificate leaf[subject.OU] = "2ENEDJHX95" and certificate leaf[field.1.2.840.113635.100.6.1.13] /* exists */ and !(entitlement["com.apple.security.get-task-allow"] exists)"#

    /// Compatibility alias: defaults to the Debug requirement, as in PowerHelperConstants.
    public static let clientRequirement = debugClientRequirement

    /// App verifies the Debug fan helper.
    public static let debugHelperRequirement =
        #"identifier "com.hermes.Chorus.debug.FanHelper" and anchor apple generic and certificate leaf[subject.OU] = "2ENEDJHX95""#

    public static let releaseHelperRequirement =
        #"identifier "com.hermes.Chorus.FanHelper" and anchor apple generic and certificate leaf[subject.OU] = "2ENEDJHX95" and certificate leaf[field.1.2.840.113635.100.6.1.13] /* exists */ and !(entitlement["com.apple.security.get-task-allow"] exists)"#

    /// Compatibility alias: defaults to the Debug requirement, as in PowerHelperConstants.
    public static let helperRequirement = debugHelperRequirement

    public static func clientRequirement(forRelease: Bool) -> String {
        forRelease ? releaseClientRequirement : debugClientRequirement
    }

    public static func helperRequirement(forRelease: Bool) -> String {
        forRelease ? releaseHelperRequirement : debugHelperRequirement
    }
    public static func validateRequirementSyntax(_ requirement: String) -> Bool {
        var secReq: SecRequirement?
        let status = SecRequirementCreateWithString(requirement as CFString, [], &secReq)
        return status == errSecSuccess && secReq != nil
    }
}

/// XPC has only these two methods. It accepts no RPM, percentage, or SMC key name.
@objc(ChorusFanHelperXPC)
public protocol ChorusFanHelperXPC {
    /// level 0 hands back, 1 is 60%, 2 is 85%.
    func setCooling(
        _ level: Int,
        ticket: String,
        hotCelsius: Int,
        withReply reply: @escaping (Data?, String?) -> Void
    )

    func status(withReply reply: @escaping (Data) -> Void)
}

public enum FanHelperRecoveryState: String, Codable, Sendable, Equatable {
    case none
    /// Same boot, handing fans back.
    case restoring
    /// Different boot or an untrusted record. Read-only wait.
    case unconfirmed
}

public enum FanHelperPhase: String, Codable, Sendable, Equatable {
    case released
    case takingOver
    case stage1
    case steppingUp
    case stage2
    case handingBack
    case blocked
    case sleeping
}

public enum FanHelperError: String, Codable, Sendable, Equatable, Error {
    case invalidLevel
    case invalidTicket
    case notHolder
    case busy
    case needsStage1
    case leaseExpired
    case rejected
    case releasing
    case unconfirmed
    case sleeping
    case unsupportedModel
    case ftstPresent
    case thermalPressure
    case temperatureUnreadable
    case limitsUnreadable
    case fansNotSystemControlled
    case otherProgram
    case recordWriteFailed
    case modeRejected
    case modeNotConfirmed
    case targetRejected
    case readbackMismatch
    case takeoverTimeout
    case cancelled
    case invalidHotCelsius
    case tooEarly
    case notHot
    case protection
    case temperatureLost
    case lease
    case disconnected
    case handBackFailed
    case unavailable
}

public struct FanHelperStatus: Codable, Sendable, Equatable {
    public var level: Int
    public var isHolder: Bool
    public var stage1Elapsed: Double
    public var ticket: String
    public var error: String?
    public var recovery: FanHelperRecoveryState
    public var phase: FanHelperPhase
    public var actualRPM: [Double]
    public var reason: String?
    public var hasRecord: Bool
    public var holderExists: Bool

    public init(
        level: Int,
        isHolder: Bool,
        stage1Elapsed: Double,
        ticket: String,
        error: String?,
        recovery: FanHelperRecoveryState,
        phase: FanHelperPhase,
        actualRPM: [Double] = [],
        reason: String? = nil,
        hasRecord: Bool = false,
        holderExists: Bool = false
    ) {
        self.level = level
        self.isHolder = isHolder
        self.stage1Elapsed = stage1Elapsed
        self.ticket = ticket
        self.error = error
        self.recovery = recovery
        self.phase = phase
        self.actualRPM = actualRPM
        self.reason = reason
        self.hasRecord = hasRecord
        self.holderExists = holderExists
    }

    public func encoded() -> Data {
        (try? JSONEncoder().encode(self)) ?? Data()
    }

    public static func decode(_ data: Data) -> FanHelperStatus? {
        try? JSONDecoder().decode(FanHelperStatus.self, from: data)
    }
}
