import Foundation
import Security

/// Independent fan helper. Debug identifier only; Release does not embed this helper.
public enum FanHelperConstants {
    public static let machServiceName = "com.hermes.Chorus.debug.FanHelper"
    public static let daemonPlistName = "com.hermes.Chorus.debug.FanHelper.plist"
    public static let executableName = "ChorusFanHelper"
    public static let teamID = "2ENEDJHX95"
    public static let recoveryDirectory = "/Library/Application Support/com.hermes.Chorus.debug.FanHelper"
    public static let leaseSeconds: Double = 15
    public static let stageSeconds: Double = 60
    public static let observationSeconds: Double = 5

    /// Helper verifies the Debug app.
    public static let clientRequirement =
        #"identifier "com.hermes.Chorus.debug" and anchor apple generic and certificate leaf[subject.OU] = "2ENEDJHX95""#

    /// App verifies the fan helper.
    public static let helperRequirement =
        #"identifier "com.hermes.Chorus.debug.FanHelper" and anchor apple generic and certificate leaf[subject.OU] = "2ENEDJHX95""#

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
