// L00 靠離鎖定 spike。獨立小工具，不進產品 App。
// 只有鎖定，沒有解除鎖定、密碼、按鍵合成，也不以管理者權限執行。
//
// 建置：scripts/spike-away-lock/build.sh
// 子命令：discover scan locktest away check selftest

import AppKit
import CoreBluetooth
import CoreGraphics
import CryptoKit
import Darwin
import Foundation
import IOKit
import IOKit.pwr_mgt
import notify

// MARK: - 純判斷（away 與 check 共用）

enum SpikeLogic {
    static let gapLimitSeconds = 15.0
    static let cond1MinSeconds = 3600.0
    static let heartbeatGapSeconds = 2.5
    static let cond2ReturnSeconds = 120.0
    static let cond2OffSeconds = 30.0
    static let cond4LimitSeconds = 15.0
    static let rssiUnknown = 127
    static let noteLateSeconds = 10.0
    static let liveHeartbeatSeconds = 3.0
    static let seatMinSeconds = 180.0
    static let powerMinSeconds = 28800.0
    static let lockConfirmSeconds = 15.0
    static let wakeResultsNeeded = 3

    /// lastNear 只在 RSSI 已知且不低於 T 時更新。127 算收到封包，但不更新 lastNear。
    static func shouldUpdateLastNear(rssi: Int, threshold: Int) -> Bool {
        if rssi == rssiUnknown { return false }
        return rssi >= threshold
    }

    static func isAway(now: Double, lastNear: Double?, window: Double) -> Bool {
        guard let lastNear else { return false }
        return now - lastNear >= window
    }

    /// 含頭尾邊界的最大間隔。packetTimes 為牆鐘秒。
    static func maxPacketGap(start: Double, end: Double, packetTimes: [Double]) -> Double {
        let times = packetTimes.sorted()
        if times.isEmpty { return max(0, end - start) }
        var maxGap = times[0] - start
        if times.count >= 2 {
            for i in 1..<times.count {
                maxGap = max(maxGap, times[i] - times[i - 1])
            }
        }
        maxGap = max(maxGap, end - times[times.count - 1])
        return maxGap
    }

    static func intervalPasses(_ gap: Double, limit: Double = gapLimitSeconds) -> Bool {
        gap <= limit
    }

    static func heartbeatHasGap(times: [Double], start: Double, end: Double, maxGap: Double = heartbeatGapSeconds) -> Bool {
        let beats = times.sorted()
        if beats.isEmpty { return true }
        if beats[0] - start > maxGap { return true }
        if beats.count >= 2 {
            for i in 1..<beats.count {
                if beats[i] - beats[i - 1] > maxGap { return true }
            }
        }
        if end - beats[beats.count - 1] > maxGap { return true }
        return false
    }

    static func macDidSleep(continuousElapsed: Double, suspendingElapsed: Double, slack: Double = 2.0) -> Bool {
        continuousElapsed - suspendingElapsed > slack
    }

    static func lockDelayPasses(lockTime: Double, t0: Double, limit: Double = cond4LimitSeconds) -> Bool {
        lockTime - t0 <= limit
    }

    /// 螢幕沒熄滅記「未熄屏」，不可記成可喚醒。
    static func wakeLabel(screensSlept: Bool, screensWoke: Bool?) -> String {
        if !screensSlept { return "未熄屏" }
        guard let screensWoke else { return "未記錄" }
        return screensWoke ? "可喚醒" : "未喚醒"
    }

    struct LockTrial: Equatable {
        var method: String
        var assertion: String
        var sessionLocked: Bool
        var lockScreenAppeared: Bool?
        var screensSlept: Bool
        var screensWoke: Bool?
    }

    struct MethodCondition3 {
        var method: String
        var noneLocked: Int
        var noneTotal: Int
        var holdLocked: Int
        var holdTotal: Int
        var noneLockScreen: Int
        var holdLockScreen: Int
        var noneWake: String
        var holdWake: String
        var passed: Bool
        var missingHuman: Bool
    }

    /// 同一種方法必須在有、無 assertion 兩種狀態各 3/3 鎖定且鎖定畫面出現。
    /// 喚醒結果只看同一種方法，不可拿兩種方法湊。
    static func evaluateCondition3(trials: [LockTrial]) -> (methods: [MethodCondition3], passed: Bool, bothStatesUnwakeable: Bool) {
        let methods = Array(Set(trials.map(\.method))).sorted()
        var rows: [MethodCondition3] = []
        var anyPass = false
        var bothUnwakeable = false
        for method in methods {
            let none = trials.filter { $0.method == method && $0.assertion == "none" }
            let hold = trials.filter { $0.method == method && $0.assertion == "hold" }
            let noneLocked = none.filter(\.sessionLocked).count
            let holdLocked = hold.filter(\.sessionLocked).count
            let noneScreen = none.filter { $0.lockScreenAppeared == true }.count
            let holdScreen = hold.filter { $0.lockScreenAppeared == true }.count
            let missingHuman = none.contains { $0.lockScreenAppeared == nil } || hold.contains { $0.lockScreenAppeared == nil }
                || none.count < 3 || hold.count < 3
            let noneRecorded = recordedWakes(none)
            let holdRecorded = recordedWakes(hold)
            let noneWake = summarizeWake(none)
            let holdWake = summarizeWake(hold)
            let passed = none.count >= 3 && hold.count >= 3
                && noneLocked == none.count && holdLocked == hold.count
                && noneScreen == none.count && holdScreen == hold.count
                && !missingHuman
                && noneRecorded.count >= wakeResultsNeeded
                && holdRecorded.count >= wakeResultsNeeded
            if passed { anyPass = true }
            if noneRecorded.count >= wakeResultsNeeded && holdRecorded.count >= wakeResultsNeeded
                && noneRecorded.allSatisfy({ $0 == false })
                && holdRecorded.allSatisfy({ $0 == false })
            {
                bothUnwakeable = true
            }
            rows.append(
                MethodCondition3(
                    method: method,
                    noneLocked: noneLocked,
                    noneTotal: none.count,
                    holdLocked: holdLocked,
                    holdTotal: hold.count,
                    noneLockScreen: noneScreen,
                    holdLockScreen: holdScreen,
                    noneWake: noneWake,
                    holdWake: holdWake,
                    passed: passed,
                    missingHuman: missingHuman
                )
            )
        }
        return (rows, anyPass && !bothUnwakeable, bothUnwakeable)
    }

    /// 未熄屏與沒有輸入都不算喚醒結果。
    static func recordedWakes(_ trials: [LockTrial]) -> [Bool] {
        trials.compactMap { trial in
            guard trial.screensSlept else { return nil }
            return trial.screensWoke
        }
    }

    static func summarizeWake(_ trials: [LockTrial]) -> String {
        if trials.isEmpty { return "缺紀錄" }
        let recorded = recordedWakes(trials)
        let unslept = trials.contains { !$0.screensSlept }
        if recorded.count < wakeResultsNeeded {
            if recorded.isEmpty && unslept { return "未熄屏" }
            if unslept { return "未記錄（含未熄屏）" }
            return "未記錄"
        }
        if recorded.allSatisfy({ $0 }) { return unslept ? "可喚醒（另有未熄屏）" : "可喚醒" }
        if recorded.allSatisfy({ !$0 }) { return unslept ? "未喚醒（另有未熄屏）" : "未喚醒" }
        return "結果不一致"
    }

    /// 第 10 次鎖定後，要確認已鎖定或滿 15 秒才結束。
    static func tenthLockShouldFinish(confirmed: Bool, waited: Double) -> Bool {
        confirmed || waited >= lockConfirmSeconds
    }

    /// 等待確認期間不可重新待命。
    static func mayRearm(waitingForConfirm: Bool) -> Bool {
        !waitingForConfirm
    }

    static func heartbeatStillLive(lastHeartbeat: Double?, now: Double) -> Bool {
        guard let lastHeartbeat else { return false }
        return now - lastHeartbeat <= liveHeartbeatSeconds && now >= lastHeartbeat
    }

    struct AwayMachine {
        var armed = false
        var lockedThisEpisode = false
        var lockCount = 0
        var maxLocks = 10

        mutating func sawNear() {
            if !lockedThisEpisode {
                armed = true
            }
        }

        mutating func sessionIsOpen(sawNearSinceOpen: Bool) {
            if lockedThisEpisode && sawNearSinceOpen {
                lockedThisEpisode = false
                armed = true
            } else if lockedThisEpisode {
                armed = false
            }
        }

        mutating func tryLock(isAway: Bool) -> Bool {
            guard armed, !lockedThisEpisode, isAway, lockCount < maxLocks else { return false }
            lockedThisEpisode = true
            armed = false
            lockCount += 1
            return true
        }
    }
}

// MARK: - 時鐘與系統讀取

enum Clocks {
    private static let timebase: mach_timebase_info_data_t = {
        var info = mach_timebase_info_data_t()
        mach_timebase_info(&info)
        return info
    }()

    static func wall() -> Double { Date().timeIntervalSince1970 }

    static func continuous() -> Double { nanos(mach_continuous_time()) }

    static func suspending() -> Double { nanos(mach_absolute_time()) }

    private static func nanos(_ ticks: UInt64) -> Double {
        Double(ticks) * Double(timebase.numer) / Double(timebase.denom) / 1_000_000_000
    }

    static func iso(_ wall: Double) -> String {
        let date = Date(timeIntervalSince1970: wall)
        let f = ISO8601DateFormatter()
        f.formatOptions = [.withInternetDateTime, .withFractionalSeconds]
        f.timeZone = TimeZone(identifier: "Asia/Taipei")
        return f.string(from: date)
    }
}

enum HIDIdle {
    /// 只讀實體輸入（hidSystemState），避免合成輸入把 t0 往後推。
    static func seconds() -> Double {
        let any = CGEventType(rawValue: UInt32.max) ?? .null
        return CGEventSource.secondsSinceLastEventType(.hidSystemState, eventType: any)
    }

    static func lastInputWall(now: Double = Clocks.wall()) -> Double {
        now - seconds()
    }
}

enum SessionLock {
    /// 只讀目前 session 是否鎖定。不送出任何輸入。
    /// 未鎖定時 IOConsoleUsers 常常沒有 CGSSessionScreenIsLocked 鍵，此時改讀
    /// com.apple.screenIsLocked 的 notify state。鎖定後該鍵是否出現，要等 Fi 做條件 3 才能確認。
    static func isLocked() -> Bool? {
        if let fromRegistry = lockedFromConsoleUsers() { return fromRegistry }
        if let fromNotify = lockedFromNotify() { return fromNotify }
        guard let dict = CGSessionCopyCurrentDictionary() as? [String: Any] else { return nil }
        if let n = dict["CGSSessionScreenIsLocked"] as? NSNumber { return n.boolValue }
        if let b = dict["CGSSessionScreenIsLocked"] as? Bool { return b }
        return consoleSessionPresent() ? false : nil
    }

    private static let lockNotifyToken: Int32 = {
        var token: Int32 = 0
        _ = notify_register_check("com.apple.screenIsLocked", &token)
        return token
    }()

    private static func lockedFromNotify() -> Bool? {
        var state: UInt64 = 0
        guard notify_get_state(lockNotifyToken, &state) == NOTIFY_STATUS_OK else { return nil }
        return state != 0
    }

    private static func consoleUsers() -> [[String: Any]]? {
        let root = IORegistryGetRootEntry(kIOMainPortDefault)
        guard root != 0 else { return nil }
        defer { IOObjectRelease(root) }
        guard let unmanaged = IORegistryEntryCreateCFProperty(root, "IOConsoleUsers" as CFString, kCFAllocatorDefault, 0) else {
            return nil
        }
        return unmanaged.takeRetainedValue() as? [[String: Any]]
    }

    private static func consoleSessionPresent() -> Bool {
        guard let users = consoleUsers() else { return false }
        return users.contains { user in
            (user["kCGSSessionOnConsoleKey"] as? Bool)
                ?? (user["kCGSSessionOnConsoleKey"] as? NSNumber)?.boolValue
                ?? false
        }
    }

    private static func lockedFromConsoleUsers() -> Bool? {
        guard let users = consoleUsers() else { return nil }
        for user in users {
            let onConsole = (user["kCGSSessionOnConsoleKey"] as? Bool)
                ?? (user["kCGSSessionOnConsoleKey"] as? NSNumber)?.boolValue
                ?? false
            guard onConsole else { continue }
            if let n = user["CGSSessionScreenIsLocked"] as? NSNumber { return n.boolValue }
            if let b = user["CGSSessionScreenIsLocked"] as? Bool { return b }
        }
        return nil
    }
}

enum Displays {
    static func onlineIDs() -> [CGDirectDisplayID] {
        var count: UInt32 = 0
        CGGetOnlineDisplayList(0, nil, &count)
        guard count > 0 else { return [CGMainDisplayID()] }
        var ids = [CGDirectDisplayID](repeating: 0, count: Int(count))
        CGGetOnlineDisplayList(count, &ids, &count)
        return Array(ids.prefix(Int(count)))
    }

    static func allAsleep() -> Bool {
        let ids = onlineIDs()
        guard !ids.isEmpty else { return CGDisplayIsAsleep(CGMainDisplayID()) != 0 }
        return ids.allSatisfy { CGDisplayIsAsleep($0) != 0 }
    }

    static func anyAwake() -> Bool {
        onlineIDs().contains { CGDisplayIsAsleep($0) == 0 }
    }
}

enum Assertions {
    static let displaySleepType = "PreventUserIdleDisplaySleep"
    static let systemSleepType = "PreventUserIdleSystemSleep"

    /// 拒絕開始只看 PreventUserIdleDisplaySleep，不算 UserIsActive。
    static func displaySleepHolders() -> [(pid: Int, name: String)] {
        holders(ofType: displaySleepType)
    }

    static func snapshot() -> [String: Any] {
        var statusRef: Unmanaged<CFDictionary>?
        var status: [String: Any] = [:]
        if IOPMCopyAssertionsStatus(&statusRef) == kIOReturnSuccess, let statusRef {
            status = statusRef.takeRetainedValue() as? [String: Any] ?? [:]
        }
        return [
            "PreventUserIdleDisplaySleep": status[displaySleepType] ?? 0,
            "UserIsActiveIgnored": true,
            "displaySleepHolders": displaySleepHolders().map { ["pid": $0.pid, "name": $0.name] },
        ]
    }

    static func holders(ofType type: String) -> [(pid: Int, name: String)] {
        var dictRef: Unmanaged<CFDictionary>?
        guard IOPMCopyAssertionsByProcess(&dictRef) == kIOReturnSuccess, let dictRef else { return [] }
        let dict = dictRef.takeRetainedValue() as NSDictionary
        var result: [(Int, String)] = []
        for (key, value) in dict {
            let pid = (key as? NSNumber)?.intValue ?? 0
            guard let list = value as? [[String: Any]] else { continue }
            for item in list {
                let assertionType = item[kIOPMAssertionTypeKey as String] as? String
                    ?? item["AssertType"] as? String
                    ?? ""
                if assertionType == type {
                    let name = item[kIOPMAssertionNameKey as String] as? String
                        ?? item["AssertName"] as? String
                        ?? ""
                    result.append((pid, name))
                }
            }
        }
        return result
    }

    final class Hold {
        private var ids: [IOPMAssertionID] = []

        func acquire(type: String, name: String) -> Bool {
            var ident = IOPMAssertionID(0)
            let kr = IOPMAssertionCreateWithName(
                type as CFString,
                IOPMAssertionLevel(kIOPMAssertionLevelOn),
                name as CFString,
                &ident
            )
            if kr == kIOReturnSuccess {
                ids.append(ident)
                return true
            }
            return false
        }

        func releaseAll() {
            for ident in ids {
                IOPMAssertionRelease(ident)
            }
            ids.removeAll()
        }

        deinit { releaseAll() }
    }
}

enum LockActions {
    static func pmsetDisplaysleepnow() -> (status: Int32, stderr: String) {
        run("/usr/bin/pmset", ["displaysleepnow"])
    }

    /// 以 dlopen 呼叫 SACLockScreenImmediate。只鎖定。
    static func sacLockScreenImmediate() -> (ok: Bool, detail: String) {
        let path = "/System/Library/PrivateFrameworks/login.framework/login"
        guard let handle = dlopen(path, RTLD_NOW) else {
            let err = String(cString: dlerror())
            return (false, "dlopen 失敗：\(err)")
        }
        defer { dlclose(handle) }
        guard let sym = dlsym(handle, "SACLockScreenImmediate") else {
            return (false, "找不到符號")
        }
        typealias Fn = @convention(c) () -> Void
        let fn = unsafeBitCast(sym, to: Fn.self)
        fn()
        return (true, "called")
    }

    static func run(_ exe: String, _ args: [String]) -> (status: Int32, stderr: String) {
        let proc = Process()
        proc.executableURL = URL(fileURLWithPath: exe)
        proc.arguments = args
        let err = Pipe()
        proc.standardError = err
        proc.standardOutput = Pipe()
        do {
            try proc.run()
            proc.waitUntilExit()
        } catch {
            return (-1, error.localizedDescription)
        }
        let data = err.fileHandleForReading.readDataToEndOfFile()
        let text = String(data: data, encoding: .utf8) ?? ""
        return (proc.terminationStatus, text)
    }
}

enum Battery {
    static func snapshot() -> [String: Any] {
        let result = LockActions.run("/usr/bin/pmset", ["-g", "batt"])
        return ["raw": result.stderr.isEmpty ? readStdoutHint() : result.stderr]
    }

    private static func readStdoutHint() -> String {
        let proc = Process()
        proc.executableURL = URL(fileURLWithPath: "/usr/bin/pmset")
        proc.arguments = ["-g", "batt"]
        let out = Pipe()
        proc.standardOutput = out
        proc.standardError = Pipe()
        do {
            try proc.run()
            proc.waitUntilExit()
        } catch {
            return error.localizedDescription
        }
        let data = out.fileHandleForReading.readDataToEndOfFile()
        return String(data: data, encoding: .utf8) ?? ""
    }

    static func cpuSeconds() -> Double {
        var usage = rusage()
        getrusage(RUSAGE_SELF, &usage)
        let user = Double(usage.ru_utime.tv_sec) + Double(usage.ru_utime.tv_usec) / 1_000_000
        let sys = Double(usage.ru_stime.tv_sec) + Double(usage.ru_stime.tv_usec) / 1_000_000
        return user + sys
    }
}

enum Hashing {
    static func executableSHA256() -> String {
        let path = Bundle.main.executableURL ?? URL(fileURLWithPath: CommandLine.arguments[0])
        guard let data = try? Data(contentsOf: path) else { return "unavailable" }
        return SHA256.hash(data: data).map { String(format: "%02x", $0) }.joined()
    }
}

enum Paths {
    static func defaultRecordsDir() -> URL {
        if let env = ProcessInfo.processInfo.environment["SPIKE_AWAY_LOCK_RECORDS"], !env.isEmpty {
            return URL(fileURLWithPath: env, isDirectory: true)
        }
        var url = URL(fileURLWithPath: CommandLine.arguments[0]).resolvingSymlinksInPath()
        for _ in 0..<10 {
            url.deleteLastPathComponent()
            let nested = url.appendingPathComponent("scripts/spike-away-lock/records", isDirectory: true)
            if FileManager.default.fileExists(atPath: nested.path) { return nested }
            let sibling = url.appendingPathComponent("records", isDirectory: true)
            if FileManager.default.fileExists(atPath: sibling.deletingLastPathComponent().appendingPathComponent("spike-away-lock.swift").path) {
                return sibling
            }
        }
        return URL(fileURLWithPath: FileManager.default.currentDirectoryPath).appendingPathComponent("records", isDirectory: true)
    }
}

// MARK: - 紀錄

enum RecordLogError: Error {
    case alreadyExists(String)
}

final class RecordLog: @unchecked Sendable {
    let url: URL
    private let handle: FileHandle

    init(directory: URL, name: String) throws {
        try FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true)
        url = directory.appendingPathComponent(name)
        if FileManager.default.fileExists(atPath: url.path) {
            throw RecordLogError.alreadyExists(url.lastPathComponent)
        }
        let created = FileManager.default.createFile(atPath: url.path, contents: nil)
        if !created {
            throw RecordLogError.alreadyExists(url.lastPathComponent)
        }
        handle = try FileHandle(forWritingTo: url)
    }

    func write(_ object: [String: Any]) {
        var payload = sanitizeValue(object) as? [String: Any] ?? [:]
        if payload["wall"] == nil { payload["wall"] = Clocks.wall() }
        if payload["wallISO"] == nil { payload["wallISO"] = Clocks.iso(Clocks.wall()) }
        if payload["cont"] == nil { payload["cont"] = Clocks.continuous() }
        if payload["susp"] == nil { payload["susp"] = Clocks.suspending() }
        guard JSONSerialization.isValidJSONObject(payload),
              let data = try? JSONSerialization.data(withJSONObject: payload, options: [.sortedKeys])
        else {
            fputs("紀錄寫入失敗：JSON 無法序列化 kind=\(object["kind"] ?? "?")\n", stderr)
            return
        }
        handle.write(data)
        handle.write(Data([0x0A]))
        try? handle.synchronize()
        if let line = String(data: data, encoding: .utf8) {
            print(line)
        }
    }

    func close() {
        try? handle.close()
    }

    private func sanitizeValue(_ value: Any) -> Any {
        let mirror = Mirror(reflecting: value)
        if mirror.displayStyle == .optional {
            if let child = mirror.children.first {
                return sanitizeValue(child.value)
            }
            return NSNull()
        }
        if let dict = value as? [String: Any] {
            var out: [String: Any] = [:]
            for (k, v) in dict { out[k] = sanitizeValue(v) }
            return out
        }
        if let array = value as? [Any] {
            return array.map { sanitizeValue($0) }
        }
        return value
    }
}

enum JSONL {
    static func loadDirectory(_ dir: URL) -> [[String: Any]] {
        guard let files = try? FileManager.default.contentsOfDirectory(at: dir, includingPropertiesForKeys: nil) else {
            return []
        }
        var rows: [[String: Any]] = []
        let jsonl = files.filter { $0.pathExtension == "jsonl" }.sorted { $0.lastPathComponent < $1.lastPathComponent }
        for file in jsonl {
            rows.append(contentsOf: loadFile(file))
        }
        return rows
    }

    static func loadFile(_ url: URL) -> [[String: Any]] {
        guard let text = try? String(contentsOf: url, encoding: .utf8) else { return [] }
        var rows: [[String: Any]] = []
        for line in text.split(whereSeparator: \.isNewline) {
            let trimmed = line.trimmingCharacters(in: .whitespaces)
            if trimmed.isEmpty { continue }
            guard let data = trimmed.data(using: .utf8),
                  let obj = try? JSONSerialization.jsonObject(with: data) as? [String: Any]
            else { continue }
            var row = obj
            row["_file"] = url.lastPathComponent
            rows.append(row)
        }
        return rows
    }

    static func double(_ row: [String: Any], _ key: String) -> Double? {
        if let d = row[key] as? Double { return d }
        if let n = row[key] as? NSNumber { return n.doubleValue }
        if let i = row[key] as? Int { return Double(i) }
        return nil
    }

    static func bool(_ row: [String: Any], _ key: String) -> Bool? {
        if let b = row[key] as? Bool { return b }
        if let n = row[key] as? NSNumber { return n.boolValue }
        return nil
    }

    static func string(_ row: [String: Any], _ key: String) -> String? {
        row[key] as? String
    }

    static func int(_ row: [String: Any], _ key: String) -> Int? {
        if let i = row[key] as? Int { return i }
        if let n = row[key] as? NSNumber { return n.intValue }
        return nil
    }
}

// MARK: - CLI

struct CLI {
    var command: String
    var records: URL
    var phone: String?
    var seconds: Double?
    var until: Date?
    var threshold: Int?
    var window: Double?
    var active = false
    var ticksOnly = false
    var scenario: String?
    var fiPresent = false
    var method: String = "pmset"
    var assertion: String = "none"
    var trial: Int = 1
    var fiLockScreen: Bool?
    var fiLoginVisible: Bool?
    var fiLockScreenRaw: String?
    var fiLoginVisibleRaw: String?
    var sawFiLockScreen = false
    var sawFiLoginVisible = false
    var sawMethod = false
    var sawAssertion = false
    var sawTrial = false
    var help = false

    static func parse(_ args: [String]) -> CLI {
        var rest = Array(args.dropFirst())
        rest.removeAll { $0.hasPrefix("-NS") || $0.hasPrefix("-Apple") }
        let command = rest.first ?? "help"
        var cli = CLI(command: command, records: Paths.defaultRecordsDir())
        var i = 1
        while i < rest.count {
            let a = rest[i]
            func take() -> String? {
                i += 1
                return i < rest.count ? rest[i] : nil
            }
            switch a {
            case "--records":
                if let v = take() { cli.records = URL(fileURLWithPath: v, isDirectory: true) }
            case "--phone":
                cli.phone = take()
            case "--seconds":
                if let v = take() { cli.seconds = Double(v) }
            case "--until":
                if let v = take() { cli.until = parseUntil(v) }
            case "--T":
                if let v = take() { cli.threshold = Int(v) }
            case "--W":
                if let v = take() { cli.window = Double(v) }
            case "--active":
                cli.active = true
            case "--ticks-only":
                cli.ticksOnly = true
            case "--scenario":
                cli.scenario = take()
            case "--fi-present":
                cli.fiPresent = true
            case "--method":
                cli.sawMethod = true
                if let v = take() { cli.method = v }
            case "--assertion":
                cli.sawAssertion = true
                if let v = take() { cli.assertion = v }
            case "--trial":
                cli.sawTrial = true
                if let v = take(), let n = Int(v) { cli.trial = n }
            case "--fi-lock-screen":
                cli.sawFiLockScreen = true
                let raw = take()
                cli.fiLockScreenRaw = raw
                cli.fiLockScreen = parseYesNoStrict(raw)
            case "--fi-login-visible":
                cli.sawFiLoginVisible = true
                let raw = take()
                cli.fiLoginVisibleRaw = raw
                cli.fiLoginVisible = parseYesNoStrict(raw)
            case "--help", "-h":
                cli.help = true
            default:
                break
            }
            i += 1
        }
        return cli
    }

    static func parseYesNo(_ raw: String?) -> Bool? {
        switch raw?.lowercased() {
        case "yes", "y", "true", "1": return true
        case "no", "n", "false", "0": return false
        default: return nil
        }
    }

    static func parseYesNoStrict(_ raw: String?) -> Bool? {
        switch raw?.lowercased() {
        case "yes": return true
        case "no": return false
        default: return nil
        }
    }

    static func parseUntil(_ raw: String) -> Date? {
        let f = ISO8601DateFormatter()
        f.formatOptions = [.withInternetDateTime, .withFractionalSeconds]
        if let d = f.date(from: raw) { return d }
        f.formatOptions = [.withInternetDateTime]
        return f.date(from: raw)
    }
}

func printHelp() {
    print(
        """
        SpikeAwayLock — L00 靠離鎖定 spike
        子命令：
          discover [--seconds 20]
          scan --phone UUID [--seconds 3600] [--active] [--ticks-only] [--scenario NAME]
          locktest --fi-present --method pmset|sac --assertion none|hold --trial N
          note --fi-present --method pmset|sac --assertion none|hold --trial N --fi-lock-screen yes|no --fi-login-visible yes|no
          note --fi-present --scenario cond2-reboot|cond2-bt-phone
          away --fi-present --phone UUID --T N --W SEC --until ISO8601 [--method pmset|sac] [--scenario NAME]
          check [--records DIR]
          selftest
        鎖定測試只在 Fi 在場時執行。鎖定畫面與登入畫面要在測試結束後用 note 補記。可用 pkill -x SpikeAwayLock 停止。
        """
    )
}

// MARK: - check

struct CheckReport {
    var lines: [String]
    var anyPassed: Bool
}

enum Checker {
    static func run(records dir: URL) -> CheckReport {
        let rows = JSONL.loadDirectory(dir)
        var lines: [String] = []
        var passedFlags: [Bool] = []

        let c1 = checkCond1(rows)
        let c2 = checkCond2(rows)
        let c3 = checkCond3(rows)
        let c4 = checkCond4(rows)
        let power = checkPower(rows)

        lines.append(contentsOf: c1.lines)
        lines.append(contentsOf: c2.lines)
        lines.append(contentsOf: c3.lines)
        lines.append(contentsOf: c4.lines)
        lines.append(contentsOf: power)
        passedFlags = [c1.passed, c2.passed, c3.passed, c4.passed]

        let anyPassed = passedFlags.contains(true)
        if rows.isEmpty {
            lines.append("結論：No-Go（紀錄未齊，暫定）；L01–L05、T40、V40 尚未取消")
        } else if passedFlags.allSatisfy({ $0 }) {
            lines.append("結論：四條機器與人工欄位都齊且成立時才可改寫 Go；目前 check 顯示四條皆成立")
        } else {
            lines.append("結論：No-Go（紀錄未齊，暫定）；L01–L05、T40、V40 尚未取消")
        }
        if rows.isEmpty {
            // 空紀錄不得顯示任一條已成立。
            lines = lines.map { line in
                line.replacingOccurrences(of: "成立", with: "缺紀錄")
            }
        }
        return CheckReport(lines: lines, anyPassed: anyPassed)
    }

    static func headers(_ rows: [[String: Any]], tool: String) -> [[String: Any]] {
        rows.filter { JSONL.string($0, "kind") == "header" && JSONL.string($0, "tool") == tool }
    }

    static func fileRows(_ rows: [[String: Any]], file: String) -> [[String: Any]] {
        rows.filter { JSONL.string($0, "_file") == file }
    }

    static func checkCond1(_ rows: [[String: Any]]) -> (lines: [String], passed: Bool) {
        let scans = headers(rows, tool: "scan").filter {
            let scenario = JSONL.string($0, "scenario") ?? ""
            return scenario == "cond1" || scenario == "cond1-active"
        }
        if scans.isEmpty {
            return (["條件 1：缺紀錄"], false)
        }
        var lines = ["條件 1："]
        var anyPass = false
        for header in scans {
            let file = JSONL.string(header, "_file") ?? ""
            let scenario = JSONL.string(header, "scenario") ?? ""
            let part = fileRows(rows, file: file)
            let start = JSONL.double(header, "startedWall") ?? JSONL.double(header, "wall") ?? 0
            let footer = part.last { JSONL.string($0, "kind") == "footer" }
            let end = footer.flatMap { JSONL.double($0, "wall") } ?? start
            let packets = part.filter { JSONL.string($0, "kind") == "packet" }.compactMap { JSONL.double($0, "wall") }
            let beats = part.filter { JSONL.string($0, "kind") == "heartbeat" }.compactMap { JSONL.double($0, "wall") }
            let gap = SpikeLogic.maxPacketGap(start: start, end: end, packetTimes: packets)
            let duration = end - start
            let hbGap = SpikeLogic.heartbeatHasGap(times: beats, start: start, end: end)
            let cont0 = JSONL.double(header, "startedCont") ?? JSONL.double(header, "cont") ?? 0
            let susp0 = JSONL.double(header, "startedSusp") ?? JSONL.double(header, "susp") ?? 0
            let cont1 = footer.flatMap { JSONL.double($0, "cont") } ?? cont0
            let susp1 = footer.flatMap { JSONL.double($0, "susp") } ?? susp0
            let slept = SpikeLogic.macDidSleep(continuousElapsed: cont1 - cont0, suspendingElapsed: susp1 - susp0)
            let machine = duration >= SpikeLogic.cond1MinSeconds
                && SpikeLogic.intervalPasses(gap)
                && !hbGap
                && !slept
                && footer != nil
            if scenario == "cond1-active" {
                lines.append(
                    "  \(file) 時長=\(fmt(duration))s 最大間隔=\(fmt(gap))s 心跳缺口=\(hbGap) 睡眠=\(slept) 機器部分=\(machine ? "符合" : "未符合")"
                )
                if machine {
                    lines.append("  缺 AirPods 中斷次數，由人依 README 裁定")
                }
            } else {
                if machine { anyPass = true }
                lines.append(
                    "  \(file) 時長=\(fmt(duration))s 最大間隔=\(fmt(gap))s 心跳缺口=\(hbGap) 睡眠=\(slept) 機器部分=\(machine ? "符合" : "未符合")"
                )
            }
        }
        if !anyPass {
            lines.append("  條件 1 尚未符合")
        }
        return (lines, anyPass)
    }

    static func checkCond2(_ rows: [[String: Any]]) -> (lines: [String], passed: Bool) {
        let needed = ["cond2-reboot", "cond2-bt-phone", "cond2-bt-mac", "cond2-sleep"]
        var lines = ["條件 2："]
        var all = true
        var any = false
        for scenario in needed {
            let scans = headers(rows, tool: "scan").filter { JSONL.string($0, "scenario") == scenario }
            if scans.isEmpty {
                lines.append("  \(scenario)：缺紀錄")
                all = false
                continue
            }
            any = true
            guard let header = scans.last else { continue }
            let file = JSONL.string(header, "_file") ?? ""
            let part = fileRows(rows, file: file)
            let phone = JSONL.string(header, "phone") ?? ""
            let packets = part.filter { JSONL.string($0, "kind") == "packet" && JSONL.string($0, "id") == phone }
            let result = evaluateReturn(scenario: scenario, header: header, packets: packets, rows: part, allRows: rows)
            lines.append("  \(scenario)：\(result.detail)")
            if !result.ok { all = false }
        }
        if !any {
            return (["條件 2：缺紀錄"], false)
        }
        return (lines, all)
    }

    static func evaluateReturn(
        scenario: String,
        header: [String: Any],
        packets: [[String: Any]],
        rows: [[String: Any]],
        allRows: [[String: Any]]
    ) -> (ok: Bool, detail: String) {
        let times = packets.compactMap { JSONL.double($0, "wall") }.sorted()
        if times.isEmpty {
            return (false, "封包不足")
        }
        let needOff = scenario == "cond2-reboot" ? SpikeLogic.cond2OffSeconds : 60.0
        let file = JSONL.string(header, "_file") ?? ""
        guard let recovery = recoveryTime(scenario: scenario, header: header, rows: rows, allRows: allRows, file: file) else {
            return (false, "缺少恢復時間")
        }

        let lastBefore: Double
        let returnedAt: Double
        let interrupt: Double
        if recovery.needsNote {
            let gaps = interruptionGaps(times: times, needOff: needOff)
            guard let gap = gaps.last else {
                if let last = times.last, recovery.time - last >= needOff {
                    return (false, "恢復後沒有封包 中斷=\(fmt(recovery.time - last))s")
                }
                return (false, "中斷不足")
            }
            // 要看每一段靜默：只看最後一段時，note 之後的靜默會蓋掉過晚的 note。
            if let stale = gaps.last(where: { recovery.time - $0.end > SpikeLogic.noteLateSeconds }) {
                return (
                    false,
                    "恢復時間不可信 note 比手機晚 \(fmt(recovery.time - stale.end))s 中斷=\(fmt(stale.end - stale.start))s 恢復後=0.000s"
                )
            }
            lastBefore = gap.start
            returnedAt = gap.end
            interrupt = gap.end - gap.start
        } else {
            guard let before = times.last(where: { $0 < recovery.time }) else {
                return (false, "中斷前沒有收到識別碼")
            }
            lastBefore = before
            interrupt = recovery.interrupt ?? (recovery.time - before)
            guard let after = times.first(where: { $0 >= recovery.time }) else {
                return (false, "恢復後沒有封包 中斷=\(fmt(interrupt))s")
            }
            returnedAt = after
        }
        _ = lastBefore
        if interrupt < needOff {
            return (false, "中斷不足 中斷=\(fmt(interrupt))s")
        }

        let delay = max(0, returnedAt - recovery.time)
        if delay > SpikeLogic.cond2ReturnSeconds {
            return (
                false,
                "恢復後逾時 中斷=\(fmt(interrupt))s 恢復後=\(fmt(delay))s 識別碼=\(JSONL.string(header, "phone") ?? "")"
            )
        }
        return (
            true,
            "中斷=\(fmt(interrupt))s 恢復後=\(fmt(delay))s 識別碼=\(JSONL.string(header, "phone") ?? "")"
        )
    }

    static func interruptionGaps(times: [Double], needOff: Double) -> [(start: Double, end: Double)] {
        zip(times, times.dropFirst())
            .filter { $1 - $0 >= needOff }
            .map { (start: $0, end: $1) }
    }

    struct Recovery {
        var time: Double
        var interrupt: Double?
        var needsNote: Bool
    }

    static func recoveryTime(
        scenario: String,
        header: [String: Any],
        rows: [[String: Any]],
        allRows: [[String: Any]],
        file: String
    ) -> Recovery? {
        switch scenario {
        case "cond2-sleep":
            guard let sleep = lastSleep(rows: rows) else { return nil }
            return Recovery(time: sleep.wokeAt, interrupt: sleep.duration, needsNote: false)
        case "cond2-bt-mac":
            guard let restored = lastBluetoothRestore(rows: rows) else { return nil }
            return Recovery(time: restored.onAt, interrupt: restored.offFor, needsNote: false)
        case "cond2-bt-phone", "cond2-reboot":
            let notes = allRows.filter {
                JSONL.string($0, "kind") == "note"
                    && JSONL.string($0, "scenario") == scenario
                    && (JSONL.string($0, "target") == file || JSONL.string($0, "target") == nil)
            }
            let start = JSONL.double(header, "startedWall") ?? JSONL.double(header, "wall") ?? 0
            let usable = notes.filter { (JSONL.double($0, "wall") ?? 0) >= start }
            guard let last = usable.last, let wall = JSONL.double(last, "wall") else { return nil }
            return Recovery(time: wall, interrupt: nil, needsNote: true)
        default:
            return nil
        }
    }

    static func lastSleep(rows: [[String: Any]]) -> (wokeAt: Double, duration: Double)? {
        let beats = rows.filter { JSONL.string($0, "kind") == "heartbeat" }
        guard beats.count >= 2 else { return nil }
        var found: (Double, Double)?
        for i in 1..<beats.count {
            let prev = beats[i - 1]
            let cur = beats[i]
            let cont = (JSONL.double(cur, "cont") ?? 0) - (JSONL.double(prev, "cont") ?? 0)
            let susp = (JSONL.double(cur, "susp") ?? 0) - (JSONL.double(prev, "susp") ?? 0)
            if SpikeLogic.macDidSleep(continuousElapsed: cont, suspendingElapsed: susp) {
                let woke = JSONL.double(cur, "wall") ?? 0
                found = (woke, max(0, cont - susp))
            }
        }
        guard let found else { return nil }
        return (found.0, found.1)
    }

    static func lastBluetoothRestore(rows: [[String: Any]]) -> (onAt: Double, offFor: Double)? {
        let states = rows.filter { JSONL.string($0, "kind") == "btState" }
        var offAt: Double?
        var found: (Double, Double)?
        for row in states {
            let state = JSONL.string(row, "state") ?? ""
            let wall = JSONL.double(row, "wall") ?? 0
            if state == "poweredOff" {
                offAt = wall
            } else if state == "poweredOn", let offAt {
                found = (wall, wall - offAt)
            }
        }
        guard let found else { return nil }
        return (found.0, found.1)
    }

    static func checkCond3(_ rows: [[String: Any]]) -> (lines: [String], passed: Bool) {
        let trialsRows = rows.filter { JSONL.string($0, "kind") == "locktest" }
        if trialsRows.isEmpty {
            return (["條件 3：缺紀錄"], false)
        }
        var noteCounts = 0
        let trials: [SpikeLogic.LockTrial] = trialsRows.map { row in
            let file = JSONL.string(row, "_file") ?? ""
            let testWall = JSONL.double(row, "wall") ?? 0
            let notes = rows.filter {
                JSONL.string($0, "kind") == "note"
                    && JSONL.string($0, "target") == file
                    && (JSONL.double($0, "wall") ?? 0) > testWall
                    && JSONL.bool($0, "fiLockScreen") != nil
                    && JSONL.bool($0, "fiLoginVisible") != nil
            }
            noteCounts += notes.count
            let last = notes.last
            let input = JSONL.double(row, "inputWall")
            let woke: Bool? = input == nil ? nil : JSONL.bool(row, "screensWoke")
            return SpikeLogic.LockTrial(
                method: JSONL.string(row, "method") ?? "",
                assertion: JSONL.string(row, "assertion") ?? "",
                sessionLocked: JSONL.bool(row, "sessionLocked") ?? false,
                lockScreenAppeared: last.flatMap { JSONL.bool($0, "fiLockScreen") },
                screensSlept: JSONL.bool(row, "screensSlept") ?? false,
                screensWoke: woke
            )
        }
        let eval = SpikeLogic.evaluateCondition3(trials: trials)
        var lines = ["條件 3："]
        if noteCounts > 0 {
            lines.append("  補記次數=\(noteCounts)")
        }
        for m in eval.methods {
            lines.append(
                "  方法 \(m.method)：無 assertion 鎖定 \(m.noneLocked)/\(m.noneTotal) 鎖定畫面 \(m.noneLockScreen)/\(m.noneTotal) 喚醒 \(m.noneWake)；有 assertion 鎖定 \(m.holdLocked)/\(m.holdTotal) 鎖定畫面 \(m.holdLockScreen)/\(m.holdTotal) 喚醒 \(m.holdWake)；同一方法通過=\(m.passed)"
            )
            if m.missingHuman {
                lines.append("  方法 \(m.method) 缺測試後的補記，不得判定通過")
            }
            if m.noneWake.contains("未熄屏") || m.holdWake.contains("未熄屏") {
                lines.append("  方法 \(m.method) 有未熄屏，不計入喚醒次數")
            }
        }
        if eval.bothStatesUnwakeable {
            lines.append("  同一方法在兩種 assertion 狀態都喚不醒")
        }
        if !eval.passed {
            lines.append("  條件 3 尚未符合")
        }
        return (lines, eval.passed)
    }

    static func checkCond4(_ rows: [[String: Any]]) -> (lines: [String], passed: Bool) {
        let leaveHeaders = headers(rows, tool: "away").filter { (JSONL.string($0, "scenario") ?? "").hasPrefix("leave") }
        let leaveFiles = Set(leaveHeaders.compactMap { JSONL.string($0, "_file") })
        let leaves = rows.filter { JSONL.string($0, "kind") == "awayLock" && leaveFiles.contains(JSONL.string($0, "_file") ?? "") }
        let seats = headers(rows, tool: "away").filter { (JSONL.string($0, "scenario") ?? "").hasPrefix("seat") }
        if leaves.isEmpty && seats.isEmpty && leaveHeaders.isEmpty {
            return (["條件 4：缺紀錄"], false)
        }
        var lines = ["條件 4："]
        var confirmedLeaves = 0
        var leaveOK = true
        if leaves.isEmpty {
            lines.append("  離開：缺紀錄")
            leaveOK = false
        } else {
            let grouped = Dictionary(grouping: leaves) { JSONL.string($0, "_file") ?? "" }
            var index = 0
            for file in grouped.keys.sorted() {
                let part = fileRows(rows, file: file)
                let locks = (grouped[file] ?? []).sorted { (JSONL.double($0, "lockWall") ?? 0) < (JSONL.double($1, "lockWall") ?? 0) }
                for (offset, row) in locks.enumerated() {
                    index += 1
                    let send = JSONL.double(row, "lockWall") ?? JSONL.double(row, "wall") ?? 0
                    let t0 = JSONL.double(row, "t0") ?? 0
                    let lastNear = JSONL.double(row, "lastNear") ?? 0
                    let beforeLocked = JSONL.bool(row, "beforeLocked")
                    let nextSend = offset + 1 < locks.count ? (JSONL.double(locks[offset + 1], "lockWall") ?? JSONL.double(locks[offset + 1], "wall")) : nil
                    let confirm = part.first { beat in
                        guard JSONL.string(beat, "kind") == "heartbeat" else { return false }
                        let wall = JSONL.double(beat, "wall") ?? 0
                        guard wall >= send else { return false }
                        if let nextSend, wall >= nextSend { return false }
                        return JSONL.bool(beat, "sessionLocked") == true
                    }
                    let lockTime = confirm.flatMap { JSONL.double($0, "wall") }
                    let d0 = (lockTime ?? send) - t0
                    let dNear = (lockTime ?? send) - lastNear
                    let pass = beforeLocked == false
                        && lockTime != nil
                        && SpikeLogic.lockDelayPasses(lockTime: lockTime ?? 0, t0: t0)
                    if pass { confirmedLeaves += 1 } else { leaveOK = false }
                    let confirmText = lockTime == nil ? "未確認鎖定" : "已確認鎖定"
                    lines.append(
                        "  離開 #\(index) \(confirmText) 鎖定減最後輸入=\(fmt(d0))s 鎖定減 lastNear=\(fmt(dNear))s beforeLocked=\(beforeLocked.map(String.init) ?? "缺") （通過與否只看已確認且前者 ≤ 15 秒）"
                    )
                }
            }
            if confirmedLeaves < 10 {
                lines.append("  離開確認次數不足 10，尚未符合")
                leaveOK = false
            }
        }
        var validSeats = 0
        var falseLocks = 0
        var seatOK = true
        if seats.isEmpty {
            lines.append("  在座：缺紀錄")
            seatOK = false
        } else {
            for header in seats {
                let file = JSONL.string(header, "_file") ?? ""
                let part = fileRows(rows, file: file)
                let locks = part.filter { JSONL.string($0, "kind") == "awayLock" }.count
                falseLocks += locks
                let verdict = seatValidity(header: header, rows: part)
                if verdict.valid { validSeats += 1 }
                lines.append("  在座 \(JSONL.string(header, "scenario") ?? file) 鎖定次數=\(locks) \(verdict.detail)")
            }
            if validSeats < 10 {
                lines.append("  在座有效次數不足 10，缺紀錄")
                seatOK = false
            }
            if falseLocks > 0 { seatOK = false }
        }
        let passed = leaveOK && seatOK && confirmedLeaves >= 10 && validSeats >= 10 && falseLocks == 0
        if !passed { lines.append("  條件 4 尚未符合") }
        return (lines, passed)
    }

    static func seatValidity(header: [String: Any], rows: [[String: Any]]) -> (valid: Bool, detail: String) {
        let footer = rows.last { JSONL.string($0, "kind") == "footer" }
        guard let footer else { return (false, "無效：沒有 footer") }
        let beats = rows.filter { JSONL.string($0, "kind") == "heartbeat" }
        if beats.isEmpty || beats.contains(where: { JSONL.bool($0, "sessionLocked") != false }) {
            return (false, "無效：期間曾鎖定或鎖定狀態不明")
        }
        let cont0 = JSONL.double(header, "startedCont") ?? JSONL.double(header, "cont") ?? 0
        let susp0 = JSONL.double(header, "startedSusp") ?? JSONL.double(header, "susp") ?? 0
        let cont1 = JSONL.double(footer, "cont") ?? cont0
        let susp1 = JSONL.double(footer, "susp") ?? susp0
        if SpikeLogic.macDidSleep(continuousElapsed: cont1 - cont0, suspendingElapsed: susp1 - susp0) {
            return (false, "無效：期間睡過")
        }
        let threshold = JSONL.int(header, "T") ?? 0
        let near = rows.first { row in
            JSONL.string(row, "kind") == "packet"
                && SpikeLogic.shouldUpdateLastNear(rssi: JSONL.int(row, "rssi") ?? 127, threshold: threshold)
        }
        guard let near, let nearWall = JSONL.double(near, "wall") else {
            return (false, "無效：沒有近距離封包")
        }
        let end = JSONL.double(footer, "wall") ?? nearWall
        let held = end - nearWall
        if held < SpikeLogic.seatMinSeconds {
            return (false, "無效：近距離後只維持 \(fmt(held))s")
        }
        return (true, "有效：近距離後 \(fmt(held))s")
    }

    static func checkPower(_ rows: [[String: Any]]) -> [String] {
        let headers = headers(rows, tool: "scan").filter {
            JSONL.bool($0, "ticksOnly") == true || JSONL.string($0, "scenario") == "power8h"
        }
        if headers.isEmpty {
            return ["8 小時耗電：缺紀錄（不設門檻）"]
        }
        var lines = ["8 小時耗電（不設門檻）："]
        for header in headers {
            let file = JSONL.string(header, "_file") ?? ""
            let part = fileRows(rows, file: file)
            let prevent = JSONL.bool(header, "preventIdleSleep") ?? false
            let phone = JSONL.string(header, "phone") ?? ""
            let footer = part.last { JSONL.string($0, "kind") == "footer" }
            let start = JSONL.double(header, "startedWall") ?? JSONL.double(header, "wall") ?? 0
            let end = footer.flatMap { JSONL.double($0, "wall") } ?? start
            let duration = end - start
            let packetRows = part.filter { JSONL.string($0, "kind") == "packet" }.count
            let beatCount = part.filter { JSONL.string($0, "kind") == "heartbeat" }.compactMap { JSONL.int($0, "packetCount") }.max() ?? 0
            let packets = max(packetRows, beatCount)
            let cont0 = JSONL.double(header, "startedCont") ?? JSONL.double(header, "cont") ?? 0
            let susp0 = JSONL.double(header, "startedSusp") ?? JSONL.double(header, "susp") ?? 0
            let cont1 = footer.flatMap { JSONL.double($0, "cont") } ?? cont0
            let susp1 = footer.flatMap { JSONL.double($0, "susp") } ?? susp0
            let slept = footer != nil && SpikeLogic.macDidSleep(continuousElapsed: cont1 - cont0, suspendingElapsed: susp1 - susp0)
            lines.append("  \(file) 時長=\(fmt(duration))s 封包=\(packets) 阻止閒置睡眠=\(prevent)")
            if phone.isEmpty || packets == 0 || footer == nil {
                lines.append("  不算耗電紀錄")
            } else {
                lines.append("  列為耗電紀錄")
            }
            if duration < SpikeLogic.powerMinSeconds {
                lines.append("  未滿 8 小時")
            }
            if slept {
                lines.append("  期間睡過")
            }
        }
        return lines
    }

    static func fmt(_ v: Double) -> String {
        String(format: "%.3f", v)
    }
}

// MARK: - selftest

enum SelfTest {
    static func run() -> Int32 {
        var failed = 0
        func expect(_ name: String, _ ok: Bool) {
            if ok {
                print("PASS \(name)")
            } else {
                print("FAIL \(name)")
                failed += 1
            }
        }

        expect("gap 14.9 passes", SpikeLogic.intervalPasses(14.9))
        expect("gap 15.0 passes", SpikeLogic.intervalPasses(15.0))
        expect("gap 15.1 fails", !SpikeLogic.intervalPasses(15.1))

        let headTail = SpikeLogic.maxPacketGap(start: 0, end: 40, packetTimes: [10, 20, 30])
        expect("head gap counted", headTail == 10)
        let tail = SpikeLogic.maxPacketGap(start: 0, end: 50, packetTimes: [1, 2, 3])
        expect("tail gap counted", tail == 47)

        expect(
            "heartbeat gap detected",
            SpikeLogic.heartbeatHasGap(times: [0, 1, 2, 6], start: 0, end: 7)
        )
        expect(
            "heartbeat no gap",
            !SpikeLogic.heartbeatHasGap(times: [0, 1, 2, 3, 4], start: 0, end: 4.2)
        )

        expect("rssi 127 does not update lastNear", !SpikeLogic.shouldUpdateLastNear(rssi: 127, threshold: -70))
        expect("weak rssi does not update lastNear", !SpikeLogic.shouldUpdateLastNear(rssi: -80, threshold: -70))
        expect("strong rssi updates lastNear", SpikeLogic.shouldUpdateLastNear(rssi: -60, threshold: -70))

        expect("weak signal becomes away", SpikeLogic.isAway(now: 20, lastNear: 10, window: 8))
        expect("disconnect uses same rule", SpikeLogic.isAway(now: 20, lastNear: 10, window: 8))
        expect("still near within W", !SpikeLogic.isAway(now: 17, lastNear: 10, window: 8))

        var machine = SpikeLogic.AwayMachine()
        machine.sawNear()
        expect("lock once", machine.tryLock(isAway: true))
        expect("does not lock twice", !machine.tryLock(isAway: true))
        machine.sessionIsOpen(sawNearSinceOpen: false)
        expect("still disarmed without near", !machine.tryLock(isAway: true))
        machine.sessionIsOpen(sawNearSinceOpen: true)
        machine.sawNear()
        expect("rearm after session open and near", machine.tryLock(isAway: true))

        expect("lock delay 15.0 passes", SpikeLogic.lockDelayPasses(lockTime: 115, t0: 100))
        expect("lock delay 15.1 fails", !SpikeLogic.lockDelayPasses(lockTime: 115.1, t0: 100))
        expect("unslept screen is 未熄屏", SpikeLogic.wakeLabel(screensSlept: false, screensWoke: true) == "未熄屏")

        let mixed: [SpikeLogic.LockTrial] = [
            trial("pmset", "none", locked: true, screen: true, slept: true, woke: true),
            trial("pmset", "none", locked: true, screen: true, slept: true, woke: true),
            trial("pmset", "none", locked: true, screen: true, slept: true, woke: true),
            trial("pmset", "hold", locked: false, screen: false, slept: true, woke: false),
            trial("pmset", "hold", locked: false, screen: false, slept: true, woke: false),
            trial("pmset", "hold", locked: false, screen: false, slept: true, woke: false),
        ]
        let mixedEval = SpikeLogic.evaluateCondition3(trials: mixed)
        expect("F2 same method must pass both assertion states", !mixedEval.passed)

        let splitWake: [SpikeLogic.LockTrial] =
            triple("pmset", "none", woke: true) + triple("sac", "hold", woke: true)
        let splitEval = SpikeLogic.evaluateCondition3(trials: splitWake)
        expect("F2 cannot mix wake results across methods", !splitEval.passed)

        let emptyDir = FileManager.default.temporaryDirectory.appendingPathComponent("spike-away-lock-empty-\(UUID().uuidString)")
        try? FileManager.default.createDirectory(at: emptyDir, withIntermediateDirectories: true)
        let empty = Checker.run(records: emptyDir)
        let joined = empty.lines.joined(separator: "\n")
        expect("empty check lists four missing", joined.contains("條件 1：缺紀錄") && joined.contains("條件 2：缺紀錄") && joined.contains("條件 3：缺紀錄") && joined.contains("條件 4：缺紀錄"))
        expect("empty check shows no condition passed", !empty.anyPassed && !joined.contains("條件 1 通過") && !joined.contains("已通過"))
        expect("empty check condition 4 not passed", !joined.contains("條件 4：") || joined.contains("條件 4：缺紀錄"))
        try? FileManager.default.removeItem(at: emptyDir)

        expect("tenth lock waits until confirm", !SpikeLogic.tenthLockShouldFinish(confirmed: false, waited: 0))
        expect("tenth lock finishes after confirm", SpikeLogic.tenthLockShouldFinish(confirmed: true, waited: 0.2))
        expect("tenth lock finishes after 15s", SpikeLogic.tenthLockShouldFinish(confirmed: false, waited: 15))
        expect("no rearm while confirming", !SpikeLogic.mayRearm(waitingForConfirm: true))
        expect("stale heartbeat is not live", !SpikeLogic.heartbeatStillLive(lastHeartbeat: 10, now: 20))
        expect("recent heartbeat is live", SpikeLogic.heartbeatStillLive(lastHeartbeat: 18, now: 20))

        let noInput = (0..<6).map { _ in
            SpikeLogic.LockTrial(method: "pmset", assertion: "none", sessionLocked: true, lockScreenAppeared: true, screensSlept: true, screensWoke: nil)
        }
        expect("no input is 未記錄", SpikeLogic.summarizeWake(noInput) == "未記錄")
        let noInputEval = SpikeLogic.evaluateCondition3(trials: noInput + noInput.map {
            SpikeLogic.LockTrial(method: $0.method, assertion: "hold", sessionLocked: true, lockScreenAppeared: true, screensSlept: true, screensWoke: nil)
        })
        expect("no input is not unwakeable", !noInputEval.bothStatesUnwakeable && !noInputEval.passed)

        let mixedWake = triple("pmset", "none", woke: true) + [
            SpikeLogic.LockTrial(method: "pmset", assertion: "none", sessionLocked: true, lockScreenAppeared: true, screensSlept: true, screensWoke: nil),
        ] + triple("pmset", "hold", woke: true) + [
            SpikeLogic.LockTrial(method: "pmset", assertion: "hold", sessionLocked: true, lockScreenAppeared: true, screensSlept: true, screensWoke: nil),
        ]
        expect("three wakes plus one missing input can pass", SpikeLogic.evaluateCondition3(trials: mixedWake).passed)

        runCheckerFixtures(expect: expect)

        if failed == 0 {
            print("selftest ok")
            return 0
        }
        print("selftest failed: \(failed)")
        return 1
    }

    static func trial(_ method: String, _ assertion: String, locked: Bool, screen: Bool, slept: Bool, woke: Bool) -> SpikeLogic.LockTrial {
        SpikeLogic.LockTrial(
            method: method,
            assertion: assertion,
            sessionLocked: locked,
            lockScreenAppeared: screen,
            screensSlept: slept,
            screensWoke: woke
        )
    }

    static func triple(_ method: String, _ assertion: String, woke: Bool) -> [SpikeLogic.LockTrial] {
        (0..<3).map { _ in trial(method, assertion, locked: true, screen: true, slept: true, woke: woke) }
    }

    static func runCheckerFixtures(expect: (String, Bool) -> Void) {
        let phone = "00000000-0000-0000-0000-000000000001"

        let unlocked = makeDir("unlocked-leave")
        for i in 1...10 {
            write(unlocked, "away-leave-\(i).jsonl", [
                ["kind": "header", "tool": "away", "scenario": "leave", "wall": 1000.0, "startedWall": 1000.0, "startedCont": 0.0, "startedSusp": 0.0, "T": -70],
                ["kind": "awayLock", "lockWall": 1010.0, "wall": 1010.0, "t0": 1000.0, "lastNear": 1000.0, "beforeLocked": false, "sessionLocked": false],
                ["kind": "heartbeat", "wall": 1011.0, "sessionLocked": false],
                ["kind": "footer", "wall": 1020.0, "cont": 20.0, "susp": 20.0],
            ])
        }
        for i in 1...10 {
            write(unlocked, "away-seat-\(i).jsonl", [
                ["kind": "header", "tool": "away", "scenario": "seat-\(i)", "wall": 2000.0, "startedWall": 2000.0, "T": -70],
            ])
        }
        let unlockedReport = Checker.run(records: unlocked).lines.joined(separator: "\n")
        expect("unlocked leave and empty seat do not pass cond4", unlockedReport.contains("條件 4 尚未符合") && !Checker.run(records: unlocked).anyPassed)

        let fu1Missing = makeDir("fu1-missing")
        writeLockSeries(fu1Missing, notes: false, noteWall: 50, humanOnLocktest: false, onlyOneField: false)
        let fu1MissingText = Checker.run(records: fu1Missing).lines.joined(separator: "\n")
        expect("FU-1 missing note fails", fu1MissingText.contains("條件 3 尚未符合"))

        let fu1One = makeDir("fu1-one")
        writeLockSeries(fu1One, notes: true, noteWall: 50, humanOnLocktest: false, onlyOneField: true)
        expect("FU-1 one field fails", Checker.run(records: fu1One).lines.joined(separator: "\n").contains("條件 3 尚未符合"))

        let fu1OnRow = makeDir("fu1-row")
        writeLockSeries(fu1OnRow, notes: false, noteWall: 50, humanOnLocktest: true, onlyOneField: false)
        expect("FU-1 human fields on locktest fail", Checker.run(records: fu1OnRow).lines.joined(separator: "\n").contains("條件 3 尚未符合"))

        let fu1Early = makeDir("fu1-early")
        writeLockSeries(fu1Early, notes: true, noteWall: 1, humanOnLocktest: false, onlyOneField: false)
        expect("FU-1 note before test fails", Checker.run(records: fu1Early).lines.joined(separator: "\n").contains("條件 3 尚未符合"))

        let fu1OK = makeDir("fu1-ok")
        writeLockSeries(fu1OK, notes: true, noteWall: 50, humanOnLocktest: false, onlyOneField: false)
        let fu1OKReport = Checker.run(records: fu1OK)
        expect("FU-1 notes after test pass", fu1OKReport.lines.joined(separator: "\n").contains("同一方法通過=true") && fu1OKReport.anyPassed)

        let powerBad = makeDir("power-bad")
        write(powerBad, "scan-power8h-a.jsonl", [
            ["kind": "header", "tool": "scan", "scenario": "power8h", "ticksOnly": true, "phone": "", "startedWall": 0.0, "wall": 0.0, "preventIdleSleep": true],
            ["kind": "heartbeat", "wall": 1.0, "packetCount": 0],
            ["kind": "footer", "wall": 2.0],
        ])
        let powerBadText = Checker.run(records: powerBad).lines.joined(separator: "\n")
        expect("FU-2 empty phone is not power record", powerBadText.contains("不算耗電紀錄"))

        let powerOK = makeDir("power-ok")
        write(powerOK, "scan-power8h-b.jsonl", [
            ["kind": "header", "tool": "scan", "scenario": "power8h", "ticksOnly": true, "phone": phone, "startedWall": 0.0, "wall": 0.0, "startedCont": 0.0, "startedSusp": 0.0, "preventIdleSleep": true],
            ["kind": "heartbeat", "wall": 28800.0, "packetCount": 12, "cont": 28800.0, "susp": 28800.0],
            ["kind": "footer", "wall": 28800.0, "cont": 28800.0, "susp": 28800.0],
        ])
        let powerOKText = Checker.run(records: powerOK).lines.joined(separator: "\n")
        expect("FU-2 scanned power record listed", powerOKText.contains("列為耗電紀錄") && powerOKText.contains("封包=12"))
        expect("R5 full duration not marked short", !powerOKText.contains("未滿 8 小時"))

        let powerShort = makeDir("power-short")
        write(powerShort, "scan-power8h-c.jsonl", [
            ["kind": "header", "tool": "scan", "scenario": "power8h", "ticksOnly": true, "phone": phone, "startedWall": 0.0, "wall": 0.0, "startedCont": 0.0, "startedSusp": 0.0, "preventIdleSleep": true],
            ["kind": "heartbeat", "wall": 30.0, "packetCount": 3, "cont": 40.0, "susp": 30.0],
            ["kind": "footer", "wall": 30.0, "cont": 40.0, "susp": 30.0],
        ])
        let powerShortText = Checker.run(records: powerShort).lines.joined(separator: "\n")
        expect("R5 short or slept power marked", powerShortText.contains("未滿 8 小時") && powerShortText.contains("期間睡過"))

        let leaveOK = makeDir("leave-ok")
        writeConfirmedLeaves(leaveOK, confirmDelay: 5, beforeLocked: false, count: 10)
        writeValidSeats(leaveOK, count: 10, lockedBeat: false, seconds: 180, near: true, footer: true)
        let leaveOKText = Checker.run(records: leaveOK).lines.joined(separator: "\n")
        expect("FU-3 ten confirmed leaves and seats pass", !leaveOKText.contains("條件 4 尚未符合"))

        let leaveLate = makeDir("leave-late")
        writeConfirmedLeaves(leaveLate, confirmDelay: 15.1, beforeLocked: false, count: 10)
        writeValidSeats(leaveLate, count: 10, lockedBeat: false, seconds: 180, near: true, footer: true)
        expect("FU-3 15.1s confirm fails", Checker.run(records: leaveLate).lines.joined(separator: "\n").contains("條件 4 尚未符合"))

        let leaveBefore = makeDir("leave-before")
        writeConfirmedLeaves(leaveBefore, confirmDelay: 5, beforeLocked: true, count: 10)
        writeValidSeats(leaveBefore, count: 10, lockedBeat: false, seconds: 180, near: true, footer: true)
        expect("FU-3 beforeLocked fails", Checker.run(records: leaveBefore).lines.joined(separator: "\n").contains("條件 4 尚未符合"))

        let leaveNine = makeDir("leave-nine")
        writeConfirmedLeaves(leaveNine, confirmDelay: 5, beforeLocked: false, count: 9)
        writeValidSeats(leaveNine, count: 10, lockedBeat: false, seconds: 180, near: true, footer: true)
        expect("FU-3 nine leaves fail", Checker.run(records: leaveNine).lines.joined(separator: "\n").contains("條件 4 尚未符合"))

        let seatShort = makeDir("seat-short")
        writeConfirmedLeaves(seatShort, confirmDelay: 5, beforeLocked: false, count: 10)
        writeValidSeats(seatShort, count: 10, lockedBeat: false, seconds: 179, near: true, footer: true)
        expect("FU-3 179s seat fails", Checker.run(records: seatShort).lines.joined(separator: "\n").contains("條件 4 尚未符合"))

        let seatNoNear = makeDir("seat-nonear")
        writeConfirmedLeaves(seatNoNear, confirmDelay: 5, beforeLocked: false, count: 10)
        writeValidSeats(seatNoNear, count: 10, lockedBeat: false, seconds: 180, near: false, footer: true)
        expect("FU-3 seat without near packet fails", Checker.run(records: seatNoNear).lines.joined(separator: "\n").contains("條件 4 尚未符合"))

        let seatLock = makeDir("seat-lock")
        writeConfirmedLeaves(seatLock, confirmDelay: 5, beforeLocked: false, count: 10)
        writeValidSeats(seatLock, count: 9, lockedBeat: false, seconds: 180, near: true, footer: true)
        writeValidSeats(seatLock, count: 1, lockedBeat: false, seconds: 180, near: true, footer: true, falseLock: true, startIndex: 10)
        expect("FU-3 one false lock fails", Checker.run(records: seatLock).lines.joined(separator: "\n").contains("條件 4 尚未符合"))

        let seatNine = makeDir("seat-nine")
        writeConfirmedLeaves(seatNine, confirmDelay: 5, beforeLocked: false, count: 10)
        writeValidSeats(seatNine, count: 9, lockedBeat: false, seconds: 180, near: true, footer: true)
        expect("FU-3 nine seats fail", Checker.run(records: seatNine).lines.joined(separator: "\n").contains("條件 4 尚未符合"))

        let seatR1 = makeDir("seat-r1")
        writeConfirmedLeaves(seatR1, confirmDelay: 5, beforeLocked: false, count: 10)
        writeValidSeats(seatR1, count: 10, lockedBeat: true, seconds: 180, near: true, footer: true)
        expect("R1 locked heartbeat invalidates seat", Checker.run(records: seatR1).lines.joined(separator: "\n").contains("條件 4 尚未符合"))

        let sleepOK = makeDir("sleep-ok")
        writeSleepScan(sleepOK, sleepSeconds: 300, returnAfter: 5)
        expect("FU-5 sleep then return passes", Checker.evaluateReturn(
            scenario: "cond2-sleep",
            header: JSONL.loadDirectory(sleepOK).first { JSONL.string($0, "kind") == "header" } ?? [:],
            packets: JSONL.loadDirectory(sleepOK).filter { JSONL.string($0, "kind") == "packet" },
            rows: JSONL.loadDirectory(sleepOK),
            allRows: JSONL.loadDirectory(sleepOK)
        ).ok)

        let sleepLate = makeDir("sleep-late")
        writeSleepScan(sleepLate, sleepSeconds: 300, returnAfter: 121)
        expect("FU-5 return after 121s fails", !cond2OK(sleepLate, "cond2-sleep"))

        let sleepShort = makeDir("sleep-short")
        writeSleepScan(sleepShort, sleepSeconds: 20, returnAfter: 5)
        expect("FU-5 short sleep fails", !cond2OK(sleepShort, "cond2-sleep"))

        let phoneOK = makeDir("phone-ok")
        writeNoteScan(phoneOK, scenario: "cond2-bt-phone", off: 70, noteAfterReturn: 2)
        expect("FU-5 phone bluetooth note passes", cond2OK(phoneOK, "cond2-bt-phone"))

        let phoneLateNote = makeDir("phone-late-note")
        writeNoteScan(phoneLateNote, scenario: "cond2-bt-phone", off: 70, noteAfterReturn: 11)
        let lateText = Checker.evaluateReturn(
            scenario: "cond2-bt-phone",
            header: JSONL.loadDirectory(phoneLateNote).first { JSONL.string($0, "kind") == "header" } ?? [:],
            packets: JSONL.loadDirectory(phoneLateNote).filter { JSONL.string($0, "kind") == "packet" },
            rows: JSONL.loadDirectory(phoneLateNote).filter { JSONL.string($0, "_file")?.contains("scan") == true },
            allRows: JSONL.loadDirectory(phoneLateNote)
        )
        expect("R3 late note untrusted", !lateText.ok && lateText.detail.contains("恢復時間不可信"))

        // 手機 80 秒回來，之後又靜默一段。後面那段不能蓋掉過晚的 note。
        for (scenario, back) in [("cond2-reboot", 131.0), ("cond2-bt-phone", 157.0)] {
            for (late, passes) in [(10.0, true), (10.1, false), (15.0, false)] {
                let dir = makeDir("late-note-then-quiet")
                writeNoteScan(dir, scenario: scenario, packets: [5, 10, 80, 90, 96, back, back + 9], note: 80 + late)
                let result = cond2Result(dir, scenario)
                expect(
                    "F1 \(scenario) note \(late)s late then quiet \(passes ? "passes" : "fails")",
                    result.ok == passes && result.detail.contains("恢復時間不可信") != passes
                )
            }
        }
        for (late, passes) in [(10.0, true), (10.1, false)] {
            let dir = makeDir("note-late-limit")
            writeNoteScan(dir, scenario: "cond2-bt-phone", off: 70, noteAfterReturn: late)
            expect("F1 single quiet note \(late)s late \(passes ? "passes" : "fails")", cond2OK(dir, "cond2-bt-phone") == passes)
        }

        let rebootOK = makeDir("reboot-ok")
        writeNoteScan(rebootOK, scenario: "cond2-reboot", off: 40, noteAfterReturn: 1)
        expect("FU-5 reboot note passes", cond2OK(rebootOK, "cond2-reboot"))

        let macOK = makeDir("mac-ok")
        writeMacScan(macOK, off: 70, returnAfter: 5)
        expect("FU-5 mac bluetooth restore passes", cond2OK(macOK, "cond2-bt-mac"))

        let active = makeDir("cond1-active")
        write(active, "scan-cond1-active.jsonl", cond1Rows(scenario: "cond1-active", phone: phone))
        let activeText = Checker.run(records: active).lines.joined(separator: "\n")
        expect("cond1-active missing AirPods does not pass", activeText.contains("缺 AirPods 中斷次數") && activeText.contains("條件 1 尚未符合"))

        let fu6 = makeDir("fu6")
        writeLockSeries(fu6, notes: true, noteWall: 50, humanOnLocktest: false, onlyOneField: false, input: false)
        let fu6Text = Checker.run(records: fu6).lines.joined(separator: "\n")
        expect("FU-6 no input shows 未記錄", fu6Text.contains("未記錄") && !fu6Text.contains("喚不醒") && fu6Text.contains("條件 3 尚未符合"))

        let overwrite = makeDir("overwrite")
        write(overwrite, "same.jsonl", [["kind": "header", "wall": 1.0]])
        var refused = false
        do {
            _ = try RecordLog(directory: overwrite, name: "same.jsonl")
        } catch {
            refused = true
        }
        expect("existing record is not overwritten", refused)

        let noteDir = makeDir("note-cmd")
        write(noteDir, "locktest-pmset-2026.jsonl", [
            ["kind": "header", "tool": "locktest", "method": "pmset", "assertion": "none", "trial": 1, "wall": 10.0],
            ["kind": "locktest", "method": "pmset", "assertion": "none", "trial": 1, "wall": 12.0, "sessionLocked": true, "screensSlept": true, "screensWoke": true, "inputWall": 11.0],
            ["kind": "footer", "wall": 13.0],
        ])
        let before = sha(noteDir.appendingPathComponent("locktest-pmset-2026.jsonl"))
        var noteCLI = CLI.parse(["SpikeAwayLock", "note", "--fi-present", "--method", "pmset", "--assertion", "none", "--trial", "1", "--fi-lock-screen", "yes", "--fi-login-visible", "no", "--records", noteDir.path])
        expect("note writes after completed locktest", NoteCommand.run(noteCLI) == 0)
        expect("note leaves original hash", sha(noteDir.appendingPathComponent("locktest-pmset-2026.jsonl")) == before)
        noteCLI = CLI.parse(["SpikeAwayLock", "note", "--method", "pmset", "--assertion", "none", "--trial", "1", "--fi-lock-screen", "yes", "--fi-login-visible", "no", "--records", noteDir.path])
        expect("note without fi-present refused", NoteCommand.run(noteCLI) == 2)
        let missing = CLI.parse(["SpikeAwayLock", "note", "--fi-present", "--records", noteDir.path])
        expect("note missing fields refused", NoteCommand.run(missing) == 2)

        let live = makeDir("note-live")
        let now = Clocks.wall()
        write(live, "scan-cond2-bt-phone-live.jsonl", [
            ["kind": "header", "tool": "scan", "scenario": "cond2-bt-phone", "phone": phone, "wall": now - 2, "startedWall": now - 2],
            ["kind": "heartbeat", "wall": now - 1, "sessionLocked": false],
        ])
        let liveCLI = CLI.parse(["SpikeAwayLock", "note", "--fi-present", "--scenario", "cond2-bt-phone", "--records", live.path])
        expect("R4 live scan accepts note", NoteCommand.run(liveCLI) == 0)

        let stale = makeDir("note-stale")
        write(stale, "scan-cond2-bt-phone-stale.jsonl", [
            ["kind": "header", "tool": "scan", "scenario": "cond2-bt-phone", "phone": phone, "wall": now - 30, "startedWall": now - 30],
            ["kind": "heartbeat", "wall": now - 20, "sessionLocked": false],
        ])
        let staleCLI = CLI.parse(["SpikeAwayLock", "note", "--fi-present", "--scenario", "cond2-bt-phone", "--records", stale.path])
        expect("R4 stopped scan rejects note", NoteCommand.run(staleCLI) == 2)
    }

    static func cond2OK(_ dir: URL, _ scenario: String) -> Bool {
        cond2Result(dir, scenario).ok
    }

    static func cond2Result(_ dir: URL, _ scenario: String) -> (ok: Bool, detail: String) {
        let rows = JSONL.loadDirectory(dir)
        guard let header = rows.last(where: { JSONL.string($0, "kind") == "header" && JSONL.string($0, "scenario") == scenario }) else { return (false, "缺紀錄") }
        let file = JSONL.string(header, "_file") ?? ""
        let part = rows.filter { JSONL.string($0, "_file") == file }
        let phone = JSONL.string(header, "phone") ?? ""
        let packets = part.filter { JSONL.string($0, "kind") == "packet" && JSONL.string($0, "id") == phone }
        return Checker.evaluateReturn(scenario: scenario, header: header, packets: packets, rows: part, allRows: rows)
    }

    static func makeDir(_ name: String) -> URL {
        let dir = FileManager.default.temporaryDirectory.appendingPathComponent("spike-\(name)-\(UUID().uuidString)")
        try? FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
        return dir
    }

    static func write(_ dir: URL, _ name: String, _ rows: [[String: Any]]) {
        let url = dir.appendingPathComponent(name)
        var text = ""
        for row in rows {
            guard JSONSerialization.isValidJSONObject(row),
                  let data = try? JSONSerialization.data(withJSONObject: row, options: [.sortedKeys]),
                  let line = String(data: data, encoding: .utf8)
            else { continue }
            text += line + "\n"
        }
        try? text.write(to: url, atomically: true, encoding: .utf8)
    }

    static func sha(_ url: URL) -> String {
        guard let data = try? Data(contentsOf: url) else { return "" }
        return SHA256.hash(data: data).map { String(format: "%02x", $0) }.joined()
    }

    static func writeLockSeries(_ dir: URL, notes: Bool, noteWall: Double, humanOnLocktest: Bool, onlyOneField: Bool, input: Bool = true) {
        let combos = [("none", 1), ("none", 2), ("none", 3), ("hold", 1), ("hold", 2), ("hold", 3)]
        for (assertion, trial) in combos {
            let file = "locktest-pmset-\(assertion)-\(trial).jsonl"
            var row: [String: Any] = [
                "kind": "locktest",
                "method": "pmset",
                "assertion": assertion,
                "trial": trial,
                "wall": 10.0,
                "sessionLocked": true,
                "screensSlept": true,
                "screensWoke": true,
            ]
            if input { row["inputWall"] = 11.0 }
            if humanOnLocktest {
                row["fiLockScreen"] = true
                row["fiLoginVisible"] = true
            }
            write(dir, file, [
                ["kind": "header", "tool": "locktest", "method": "pmset", "assertion": assertion, "trial": trial, "wall": 9.0],
                row,
                ["kind": "footer", "wall": 12.0],
            ])
            if notes {
                var note: [String: Any] = [
                    "kind": "note",
                    "target": file,
                    "method": "pmset",
                    "assertion": assertion,
                    "trial": trial,
                    "wall": noteWall,
                    "fiLockScreen": true,
                ]
                if !onlyOneField { note["fiLoginVisible"] = true }
                write(dir, "note-\(assertion)-\(trial).jsonl", [note])
            }
        }
    }

    static func writeConfirmedLeaves(_ dir: URL, confirmDelay: Double, beforeLocked: Bool, count: Int) {
        for i in 1...count {
            let t0 = 1000.0 + Double(i) * 100
            let send = t0 + 2
            write(dir, "away-leave-\(String(format: "%02d", i)).jsonl", [
                ["kind": "header", "tool": "away", "scenario": "leave", "wall": t0, "startedWall": t0, "startedCont": 0.0, "startedSusp": 0.0, "T": -70],
                ["kind": "awayLock", "wall": send, "lockWall": send, "t0": t0, "lastNear": t0, "beforeLocked": beforeLocked, "sessionLocked": false],
                ["kind": "heartbeat", "wall": t0 + confirmDelay, "sessionLocked": true],
                ["kind": "footer", "wall": t0 + 20, "cont": 20.0, "susp": 20.0],
            ])
        }
    }

    static func writeValidSeats(_ dir: URL, count: Int, lockedBeat: Bool, seconds: Double, near: Bool, footer: Bool, falseLock: Bool = false, startIndex: Int = 1) {
        for offset in 0..<count {
            let i = startIndex + offset
            var rows: [[String: Any]] = [
                ["kind": "header", "tool": "away", "scenario": "seat-\(i)", "wall": 5000.0, "startedWall": 5000.0, "startedCont": 0.0, "startedSusp": 0.0, "T": -70],
                ["kind": "heartbeat", "wall": 5001.0, "sessionLocked": lockedBeat, "cont": 1.0, "susp": 1.0],
            ]
            if near {
                rows.append(["kind": "packet", "wall": 5010.0, "rssi": -60, "id": "00000000-0000-0000-0000-000000000001"])
            }
            rows.append(["kind": "heartbeat", "wall": 5010.0 + seconds, "sessionLocked": lockedBeat, "cont": 10.0 + seconds, "susp": 10.0 + seconds])
            if falseLock {
                rows.append(["kind": "awayLock", "wall": 5020.0, "lockWall": 5020.0, "t0": 5019.0, "beforeLocked": false, "sessionLocked": true])
            }
            if footer {
                rows.append(["kind": "footer", "wall": 5010.0 + seconds, "cont": 10.0 + seconds, "susp": 10.0 + seconds])
            }
            write(dir, "away-seat-\(String(format: "%02d", i)).jsonl", rows)
        }
    }

    static func writeSleepScan(_ dir: URL, sleepSeconds: Double, returnAfter: Double) {
        let phone = "00000000-0000-0000-0000-000000000001"
        let wake = 10.0 + sleepSeconds
        write(dir, "scan-cond2-sleep.jsonl", [
            ["kind": "header", "tool": "scan", "scenario": "cond2-sleep", "phone": phone, "wall": 0.0, "startedWall": 0.0, "startedCont": 0.0, "startedSusp": 0.0],
            ["kind": "packet", "wall": 1.0, "id": phone, "rssi": -50],
            ["kind": "heartbeat", "wall": 10.0, "cont": 10.0, "susp": 10.0, "sessionLocked": false],
            ["kind": "heartbeat", "wall": wake, "cont": 10.0 + sleepSeconds, "susp": 10.0, "sessionLocked": false],
            ["kind": "packet", "wall": wake + returnAfter, "id": phone, "rssi": -50],
            ["kind": "footer", "wall": wake + returnAfter + 5, "cont": 15.0 + sleepSeconds + returnAfter, "susp": 15.0 + returnAfter],
        ])
    }

    static func writeNoteScan(_ dir: URL, scenario: String, off: Double, noteAfterReturn: Double) {
        writeNoteScan(dir, scenario: scenario, packets: [10, 10 + off], note: 10 + off + noteAfterReturn)
    }

    static func writeNoteScan(_ dir: URL, scenario: String, packets: [Double], note: Double) {
        let phone = "00000000-0000-0000-0000-000000000001"
        var rows: [[String: Any]] = [
            ["kind": "header", "tool": "scan", "scenario": scenario, "phone": phone, "wall": 0.0, "startedWall": 0.0],
        ]
        rows += packets.map { ["kind": "packet", "wall": $0, "id": phone, "rssi": -50] }
        rows.append(["kind": "footer", "wall": (packets.last ?? 0) + 20])
        write(dir, "scan-\(scenario).jsonl", rows)
        write(dir, "note-\(scenario).jsonl", [
            ["kind": "note", "scenario": scenario, "target": "scan-\(scenario).jsonl", "wall": note],
        ])
    }

    static func writeMacScan(_ dir: URL, off: Double, returnAfter: Double) {
        let phone = "00000000-0000-0000-0000-000000000001"
        let onAt = 10.0 + off
        write(dir, "scan-cond2-bt-mac.jsonl", [
            ["kind": "header", "tool": "scan", "scenario": "cond2-bt-mac", "phone": phone, "wall": 0.0, "startedWall": 0.0],
            ["kind": "packet", "wall": 5.0, "id": phone, "rssi": -50],
            ["kind": "btState", "wall": 10.0, "state": "poweredOff"],
            ["kind": "btState", "wall": onAt, "state": "poweredOn"],
            ["kind": "packet", "wall": onAt + returnAfter, "id": phone, "rssi": -50],
            ["kind": "footer", "wall": onAt + returnAfter + 5],
        ])
    }

    static func cond1Rows(scenario: String, phone: String) -> [[String: Any]] {
        var rows: [[String: Any]] = [
            ["kind": "header", "tool": "scan", "scenario": scenario, "phone": phone, "wall": 0.0, "startedWall": 0.0, "startedCont": 0.0, "startedSusp": 0.0],
        ]
        var t = 0.0
        while t <= 3610 {
            if Int(t) % 10 == 0 {
                rows.append(["kind": "packet", "wall": t, "id": phone, "rssi": -50])
            }
            rows.append(["kind": "heartbeat", "wall": t, "cont": t, "susp": t, "sessionLocked": false])
            t += 1
        }
        rows.append(["kind": "footer", "wall": 3610.0, "cont": 3610.0, "susp": 3610.0])
        return rows
    }
}

// MARK: - BLE 執行期

final class Radio: NSObject, CBCentralManagerDelegate, CBPeripheralDelegate, @unchecked Sendable {
    var manager: CBCentralManager!
    var target: UUID?
    var active = false
    var allowDuplicates = true
    var onPacket: ((UUID, Int, String?) -> Void)?
    var onState: ((CBManagerState) -> Void)?
    var connecting: CBPeripheral?
    var rssiTimer: Timer?

    override init() {
        super.init()
        manager = CBCentralManager(delegate: self, queue: .main)
    }

    func startScan() {
        let options: [String: Any] = [
            CBCentralManagerScanOptionAllowDuplicatesKey: allowDuplicates,
        ]
        manager.scanForPeripherals(withServices: nil, options: options)
    }

    func stop() {
        rssiTimer?.invalidate()
        rssiTimer = nil
        manager.stopScan()
        if let connecting {
            manager.cancelPeripheralConnection(connecting)
        }
    }

    func centralManagerDidUpdateState(_ central: CBCentralManager) {
        onState?(central.state)
        if central.state == .poweredOn {
            startScan()
        }
    }

    func centralManager(_ central: CBCentralManager, didDiscover peripheral: CBPeripheral, advertisementData: [String: Any], rssi RSSI: NSNumber) {
        let name = peripheral.name ?? (advertisementData[CBAdvertisementDataLocalNameKey] as? String)
        onPacket?(peripheral.identifier, RSSI.intValue, name)
        guard let target, peripheral.identifier == target else { return }
        if active, connecting == nil {
            connecting = peripheral
            peripheral.delegate = self
            central.stopScan()
            central.connect(peripheral, options: nil)
        }
    }

    func centralManager(_ central: CBCentralManager, didConnect peripheral: CBPeripheral) {
        peripheral.readRSSI()
        rssiTimer = Timer.scheduledTimer(withTimeInterval: 2.0, repeats: true) { [weak self] _ in
            self?.connecting?.readRSSI()
        }
    }

    func centralManager(_ central: CBCentralManager, didFailToConnect peripheral: CBPeripheral, error: Error?) {
        connecting = nil
        startScan()
    }

    func centralManager(_ central: CBCentralManager, didDisconnectPeripheral peripheral: CBPeripheral, error: Error?) {
        connecting = nil
        rssiTimer?.invalidate()
        startScan()
    }

    func peripheral(_ peripheral: CBPeripheral, didReadRSSI RSSI: NSNumber, error: Error?) {
        onPacket?(peripheral.identifier, RSSI.intValue, peripheral.name)
    }
}

final class Runtime: NSObject, NSApplicationDelegate, @unchecked Sendable {
    let cli: CLI
    var radio: Radio?
    var log: RecordLog?
    var hold = Assertions.Hold()
    var startedWall = 0.0
    var startedCont = 0.0
    var startedSusp = 0.0
    var lastNear: Double?
    var lastNearCont: Double?
    var machine = SpikeLogic.AwayMachine()
    var heartbeat: Timer?
    var endTimer: Timer?
    var lockWatch: Timer?
    var seen: [UUID: (rssi: Int, name: String?)] = [:]
    var cond2LostAt: Double?
    var exitCode: Int32 = 0
    var packetCount = 0
    var waitingLockConfirm = false
    var lockConfirmStarted = 0.0

    init(cli: CLI) {
        self.cli = cli
    }

    func applicationDidFinishLaunching(_ notification: Notification) {
        NSApp.setActivationPolicy(.accessory)
        switch cli.command {
        case "discover":
            startDiscover()
        case "scan":
            startScan()
        case "locktest":
            startLockTest()
        case "away":
            startAway()
        default:
            finish(2)
        }
    }

    func finish(_ code: Int32) {
        heartbeat?.invalidate()
        endTimer?.invalidate()
        lockWatch?.invalidate()
        radio?.stop()
        hold.releaseAll()
        if let log {
            log.write([
                "kind": "footer",
                "cpuSeconds": Battery.cpuSeconds(),
                "battery": Battery.snapshot(),
                "preventIdleSleepReleased": true,
            ])
            log.close()
        }
        exitCode = code
        exit(code)
    }

    func makeLog(prefix: String) throws -> RecordLog {
        let stamp = ISO8601DateFormatter().string(from: Date()).replacingOccurrences(of: ":", with: "")
        let scenario = cli.scenario ?? prefix
        return try RecordLog(directory: cli.records, name: "\(prefix)-\(scenario)-\(stamp).jsonl")
    }

    func header(tool: String, extra: [String: Any] = [:]) -> [String: Any] {
        var row: [String: Any] = [
            "kind": "header",
            "tool": tool,
            "sha256": Hashing.executableSHA256(),
            "macos": ProcessInfo.processInfo.operatingSystemVersionString,
            "startedWall": startedWall,
            "startedCont": startedCont,
            "startedSusp": startedSusp,
            "startedISO": Clocks.iso(startedWall),
            "assertions": Assertions.snapshot(),
            "scenario": cli.scenario as Any,
            "phone": cli.phone as Any,
            "T": cli.threshold as Any,
            "W": cli.window as Any,
            "active": cli.active,
            "ticksOnly": cli.ticksOnly,
        ]
        for (k, v) in extra { row[k] = v }
        return row
    }

    func armHeartbeat(log: RecordLog) {
        heartbeat = Timer.scheduledTimer(withTimeInterval: 1.0, repeats: true) { [weak self] _ in
            guard let self else { return }
            log.write([
                "kind": "heartbeat",
                "hidIdle": HIDIdle.seconds(),
                "sessionLocked": SessionLock.isLocked() as Any,
                "screensAsleep": Displays.allAsleep(),
                "packetCount": self.packetCount,
            ])
        }
    }

    func writeHeartbeatNow() {
        log?.write([
            "kind": "heartbeat",
            "hidIdle": HIDIdle.seconds(),
            "sessionLocked": SessionLock.isLocked() as Any,
            "screensAsleep": Displays.allAsleep(),
            "packetCount": packetCount,
            "lockConfirm": true,
        ])
    }

    static func bluetoothStateName(_ state: CBManagerState) -> String {
        switch state {
        case .poweredOn: return "poweredOn"
        case .poweredOff: return "poweredOff"
        case .unauthorized: return "unauthorized"
        case .unsupported: return "unsupported"
        case .resetting: return "resetting"
        case .unknown: return "unknown"
        @unknown default: return "unknown"
        }
    }

    func scheduleEnd(seconds: Double) {
        endTimer = Timer.scheduledTimer(withTimeInterval: seconds, repeats: false) { [weak self] _ in
            self?.finish(0)
        }
    }

    func startDiscover() {
        startedWall = Clocks.wall()
        startedCont = Clocks.continuous()
        startedSusp = Clocks.suspending()
        let radio = Radio()
        radio.allowDuplicates = true
        radio.onPacket = { [weak self] id, rssi, name in
            self?.seen[id] = (rssi, name)
        }
        radio.onState = { state in
            if state == .unauthorized || state == .unsupported || state == .poweredOff {
                fputs("藍牙狀態：\(state.rawValue)\n", stderr)
            }
        }
        self.radio = radio
        let seconds = cli.seconds ?? 20
        Timer.scheduledTimer(withTimeInterval: seconds, repeats: false) { [weak self] _ in
            guard let self else { return }
            print("附近裝置（名稱只顯示，不寫入 records/）：")
            for (id, info) in self.seen.sorted(by: { $0.key.uuidString < $1.key.uuidString }) {
                print("\(id.uuidString)  RSSI=\(info.rssi)  name=\(info.name ?? "")")
            }
            self.finish(0)
        }
    }

    func startScan() {
        guard let phone = cli.phone, let uuid = UUID(uuidString: phone) else {
            fputs("scan 需要合法的 --phone UUID，缺少或格式錯誤就拒絕開始\n", stderr)
            finish(2)
            return
        }
        startedWall = Clocks.wall()
        startedCont = Clocks.continuous()
        startedSusp = Clocks.suspending()
        let prevent = hold.acquire(type: Assertions.systemSleepType, name: "SpikeAwayLock scan prevent idle sleep")
        do {
            log = try makeLog(prefix: "scan")
        } catch let error as RecordLogError {
            fputs("紀錄檔已存在，拒絕覆寫：\(error)\n", stderr)
            finish(2)
            return
        } catch {
            fputs("無法寫紀錄：\(error)\n", stderr)
            finish(1)
            return
        }
        log?.write(header(tool: "scan", extra: [
            "preventIdleSleep": prevent,
            "batteryStart": Battery.snapshot(),
        ]))
        if let log { armHeartbeat(log: log) }
        let radio = Radio()
        radio.target = uuid
        radio.active = cli.active
        radio.allowDuplicates = true
        radio.onState = { [weak self] state in
            self?.log?.write([
                "kind": "btState",
                "state": Runtime.bluetoothStateName(state),
                "raw": state.rawValue,
            ])
            if state == .unauthorized || state == .unsupported || state == .poweredOff {
                fputs("藍牙狀態：\(state.rawValue)\n", stderr)
            }
        }
        radio.onPacket = { [weak self] id, rssi, _ in
            guard let self, id == uuid else { return }
            self.packetCount += 1
            let now = Clocks.wall()
            if let t = self.cli.threshold, SpikeLogic.shouldUpdateLastNear(rssi: rssi, threshold: t) {
                self.lastNear = now
            }
            if self.cli.ticksOnly { return }
            self.log?.write([
                "kind": "packet",
                "id": id.uuidString,
                "rssi": rssi,
                "lastNear": self.lastNear as Any,
            ])
        }
        self.radio = radio
        scheduleEnd(seconds: cli.seconds ?? (cli.ticksOnly ? 28800 : 3600))
    }

    func startLockTest() {
        if cli.sawFiLockScreen || cli.sawFiLoginVisible {
            fputs("鎖定畫面與登入畫面要在測試結束後用 note 補記，locktest 不接受這兩個參數\n", stderr)
            finish(2)
            return
        }
        guard cli.fiPresent else {
            fputs("locktest 需要 --fi-present，且只在 Fi 在場時執行\n", stderr)
            finish(2)
            return
        }
        if NoteCommand.existingLockTest(records: cli.records, method: cli.method, assertion: cli.assertion, trial: cli.trial) != nil {
            fputs("這個方法、assertion 與編號已經測過。重做請改用下一個 --trial\n", stderr)
            finish(2)
            return
        }
        if cli.assertion == "none" {
            let holders = Assertions.displaySleepHolders()
            if !holders.isEmpty {
                fputs("系統仍有 PreventUserIdleDisplaySleep，拒絕開始。請先結束 Chorus 等持有者。\n", stderr)
                for h in holders {
                    fputs("  pid \(h.pid) \(h.name)\n", stderr)
                }
                finish(3)
                return
            }
        }
        if cli.assertion == "hold" {
            _ = hold.acquire(type: Assertions.displaySleepType, name: "SpikeAwayLock locktest hold")
        }
        startedWall = Clocks.wall()
        startedCont = Clocks.continuous()
        startedSusp = Clocks.suspending()
        do {
            log = try makeLog(prefix: "locktest")
        } catch let error as RecordLogError {
            fputs("紀錄檔已存在，拒絕覆寫：\(error)\n", stderr)
            finish(2)
            return
        } catch {
            fputs("無法寫紀錄：\(error)\n", stderr)
            finish(1)
            return
        }
        log?.write(header(tool: "locktest", extra: [
            "method": cli.method,
            "assertion": cli.assertion,
            "trial": cli.trial,
            "preventIdleSleep": cli.assertion == "hold",
        ]))

        let beforeLocked = SessionLock.isLocked()
        var sacOK: Bool?
        var sacDetail: String?
        var pmsetStatus: Int32 = 0
        var pmsetStderr = ""
        if cli.method == "sac" {
            let sac = LockActions.sacLockScreenImmediate()
            sacOK = sac.ok
            sacDetail = sac.detail
            Thread.sleep(forTimeInterval: 0.8)
            let sleep = LockActions.pmsetDisplaysleepnow()
            pmsetStatus = sleep.status
            pmsetStderr = sleep.stderr
        } else {
            let sleep = LockActions.pmsetDisplaysleepnow()
            pmsetStatus = sleep.status
            pmsetStderr = sleep.stderr
        }

        DispatchQueue.main.asyncAfter(deadline: .now() + 2.0) { [weak self] in
            self?.finishLockTest(
                beforeLocked: beforeLocked,
                sacOK: sacOK,
                sacDetail: sacDetail,
                pmsetStatus: pmsetStatus,
                pmsetStderr: pmsetStderr
            )
        }
    }

    func finishLockTest(
        beforeLocked: Bool?,
        sacOK: Bool?,
        sacDetail: String?,
        pmsetStatus: Int32,
        pmsetStderr: String
    ) {
        let locked = SessionLock.isLocked() ?? false
        let slept = Displays.allAsleep()
        let hidBeforeWait = HIDIdle.seconds()
        waitForInput(timeout: 90) { [weak self] inputWall in
            guard let self else { return }
            Thread.sleep(forTimeInterval: 1.0)
            let woke: Bool?
            let wakeLabel: String
            if inputWall == nil {
                woke = nil
                wakeLabel = "未記錄"
            } else if !slept {
                woke = nil
                wakeLabel = SpikeLogic.wakeLabel(screensSlept: false, screensWoke: nil)
            } else {
                let didWake = Displays.anyAwake()
                woke = didWake
                wakeLabel = SpikeLogic.wakeLabel(screensSlept: true, screensWoke: didWake)
            }
            var row: [String: Any] = [
                "kind": "locktest",
                "method": self.cli.method,
                "assertion": self.cli.assertion,
                "trial": self.cli.trial,
                "beforeLocked": beforeLocked as Any,
                "sessionLocked": locked,
                "screensSlept": slept,
                "screensWoke": woke as Any,
                "wakeLabel": wakeLabel,
                "inputWall": inputWall as Any,
                "hidIdleBeforeWait": hidBeforeWait,
                "pmsetStatus": Int(pmsetStatus),
                "pmsetStderr": pmsetStderr,
            ]
            if let sacOK { row["sacOK"] = sacOK }
            if let sacDetail { row["sacDetail"] = sacDetail }
            self.log?.write(row)
            self.finish(0)
        }
    }

    func waitForInput(timeout: Double, done: @escaping @Sendable (Double?) -> Void) {
        let startIdle = HIDIdle.seconds()
        let deadline = Date().addingTimeInterval(timeout)
        Timer.scheduledTimer(withTimeInterval: 0.2, repeats: true) { timer in
            let idle = HIDIdle.seconds()
            if idle + 0.3 < startIdle || idle < 0.6 {
                timer.invalidate()
                done(HIDIdle.lastInputWall())
                return
            }
            if Date() > deadline {
                timer.invalidate()
                done(nil)
            }
        }
    }

    func startAway() {
        guard cli.fiPresent else {
            fputs("away 需要 --fi-present\n", stderr)
            finish(2)
            return
        }
        guard let phone = cli.phone, let uuid = UUID(uuidString: phone),
              let threshold = cli.threshold, let window = cli.window
        else {
            fputs("away 需要 --phone --T --W\n", stderr)
            finish(2)
            return
        }
        let endDate: Date
        if let until = cli.until {
            endDate = until
        } else if let seconds = cli.seconds {
            endDate = Date().addingTimeInterval(seconds)
        } else {
            fputs("away 必須指定 --until 或 --seconds\n", stderr)
            finish(2)
            return
        }
        startedWall = Clocks.wall()
        startedCont = Clocks.continuous()
        startedSusp = Clocks.suspending()
        _ = hold.acquire(type: Assertions.systemSleepType, name: "SpikeAwayLock away prevent idle sleep")
        do {
            log = try makeLog(prefix: "away")
        } catch let error as RecordLogError {
            fputs("紀錄檔已存在，拒絕覆寫：\(error)\n", stderr)
            finish(2)
            return
        } catch {
            finish(1)
            return
        }
        log?.write(header(tool: "away", extra: [
            "until": Clocks.iso(endDate.timeIntervalSince1970),
            "method": cli.method,
            "preventIdleSleep": true,
            "maxLocks": 10,
        ]))
        if let log { armHeartbeat(log: log) }

        let radio = Radio()
        radio.target = uuid
        radio.active = cli.active
        radio.allowDuplicates = true
        radio.onPacket = { [weak self] id, rssi, _ in
            guard let self, id == uuid else { return }
            let now = Clocks.wall()
            if SpikeLogic.shouldUpdateLastNear(rssi: rssi, threshold: threshold) {
                self.lastNear = now
                self.machine.sawNear()
            }
            self.log?.write([
                "kind": "packet",
                "id": id.uuidString,
                "rssi": rssi,
                "lastNear": self.lastNear as Any,
            ])
        }
        self.radio = radio

        lockWatch = Timer.scheduledTimer(withTimeInterval: 0.25, repeats: true) { [weak self] _ in
            self?.tickAway(window: window, endDate: endDate)
        }
        let remain = endDate.timeIntervalSinceNow
        scheduleEnd(seconds: max(1, remain))
    }

    func tickAway(window: Double, endDate: Date) {
        if Date() > endDate {
            finish(0)
            return
        }
        let now = Clocks.wall()
        let locked = SessionLock.isLocked() ?? false
        if waitingLockConfirm {
            if locked {
                writeHeartbeatNow()
                waitingLockConfirm = false
                if SpikeLogic.tenthLockShouldFinish(confirmed: true, waited: now - lockConfirmStarted), machine.lockCount >= 10 {
                    finish(0)
                }
            } else if SpikeLogic.tenthLockShouldFinish(confirmed: false, waited: now - lockConfirmStarted) {
                waitingLockConfirm = false
                if machine.lockCount >= 10 {
                    finish(0)
                }
            }
            return
        }
        if machine.lockedThisEpisode && !locked && SpikeLogic.mayRearm(waitingForConfirm: waitingLockConfirm) {
            let near = lastNear.map { now - $0 < window } ?? false
            machine.sessionIsOpen(sawNearSinceOpen: near)
        }
        if locked { return }
        let away = SpikeLogic.isAway(now: now, lastNear: lastNear, window: window)
        if machine.tryLock(isAway: away) {
            let beforeLocked = SessionLock.isLocked() ?? false
            if beforeLocked {
                return
            }
            let t0 = HIDIdle.lastInputWall(now: now)
            if cli.method == "sac" {
                _ = LockActions.sacLockScreenImmediate()
                _ = LockActions.pmsetDisplaysleepnow()
            } else {
                _ = LockActions.pmsetDisplaysleepnow()
            }
            let lockWall = Clocks.wall()
            log?.write([
                "kind": "awayLock",
                "lockWall": lockWall,
                "t0": t0,
                "lastNear": lastNear as Any,
                "beforeLocked": beforeLocked,
                "lockMinusT0": lockWall - t0,
                "lockMinusLastNear": lastNear.map { lockWall - $0 } as Any,
                "sessionLocked": SessionLock.isLocked() as Any,
                "screensSlept": Displays.allAsleep(),
                "hidSource": "hidSystemState",
            ])
            waitingLockConfirm = true
            lockConfirmStarted = lockWall
        }
    }
}

enum NoteCommand {
    static func run(_ cli: CLI) -> Int32 {
        guard cli.fiPresent else {
            fputs("note 需要 --fi-present\n", stderr)
            return 2
        }
        if let scenario = cli.scenario, scenario == "cond2-reboot" || scenario == "cond2-bt-phone" {
            return writeCond2(cli, scenario: scenario)
        }
        return writeLock(cli)
    }

    static func existingLockTest(records: URL, method: String, assertion: String, trial: Int) -> String? {
        let rows = JSONL.loadDirectory(records)
        for row in rows where JSONL.string(row, "kind") == "locktest" {
            if JSONL.string(row, "method") == method,
               JSONL.string(row, "assertion") == assertion,
               JSONL.int(row, "trial") == trial
            {
                return JSONL.string(row, "_file")
            }
        }
        return nil
    }

    static func writeLock(_ cli: CLI) -> Int32 {
        guard cli.sawMethod, cli.sawAssertion, cli.sawTrial,
              cli.sawFiLockScreen, cli.sawFiLoginVisible,
              let lockScreen = cli.fiLockScreen,
              let login = cli.fiLoginVisible
        else {
            fputs("note 缺少欄位，或鎖定畫面／登入畫面不是 yes 或 no\n", stderr)
            return 2
        }
        guard let target = existingLockTest(records: cli.records, method: cli.method, assertion: cli.assertion, trial: cli.trial) else {
            fputs("找不到已完成的測試\n", stderr)
            return 2
        }
        let stamp = ISO8601DateFormatter().string(from: Date()).replacingOccurrences(of: ":", with: "")
        let name = "note-lock-\(cli.method)-\(cli.assertion)-\(cli.trial)-\(stamp).jsonl"
        do {
            let log = try RecordLog(directory: cli.records, name: name)
            log.write([
                "kind": "header",
                "tool": "note",
                "target": target,
                "method": cli.method,
                "assertion": cli.assertion,
                "trial": cli.trial,
            ])
            log.write([
                "kind": "note",
                "target": target,
                "method": cli.method,
                "assertion": cli.assertion,
                "trial": cli.trial,
                "fiLockScreen": lockScreen,
                "fiLoginVisible": login,
            ])
            log.write(["kind": "footer"])
            log.close()
        } catch {
            fputs("無法寫補記：\(error)\n", stderr)
            return 2
        }
        return 0
    }

    static func writeCond2(_ cli: CLI, scenario: String) -> Int32 {
        let rows = JSONL.loadDirectory(cli.records)
        let scans = rows.filter {
            JSONL.string($0, "kind") == "header"
                && JSONL.string($0, "tool") == "scan"
                && JSONL.string($0, "scenario") == scenario
        }
        guard let header = scans.last, let file = JSONL.string(header, "_file") else {
            fputs("找不到進行中的掃描\n", stderr)
            return 2
        }
        let part = rows.filter { JSONL.string($0, "_file") == file }
        if part.contains(where: { JSONL.string($0, "kind") == "footer" }) {
            fputs("掃描已結束，不能補記恢復時間\n", stderr)
            return 2
        }
        let lastBeat = part.last { JSONL.string($0, "kind") == "heartbeat" }.flatMap { JSONL.double($0, "wall") }
        if !SpikeLogic.heartbeatStillLive(lastHeartbeat: lastBeat, now: Clocks.wall()) {
            fputs("最後一筆心跳已超過幾秒，掃描不像還在執行\n", stderr)
            return 2
        }
        let stamp = ISO8601DateFormatter().string(from: Date()).replacingOccurrences(of: ":", with: "")
        let name = "note-\(scenario)-\(stamp).jsonl"
        do {
            let log = try RecordLog(directory: cli.records, name: name)
            log.write([
                "kind": "header",
                "tool": "note",
                "scenario": scenario,
                "target": file,
            ])
            log.write([
                "kind": "note",
                "scenario": scenario,
                "target": file,
            ])
            log.write(["kind": "footer"])
            log.close()
        } catch {
            fputs("無法寫補記：\(error)\n", stderr)
            return 2
        }
        return 0
    }
}

// MARK: - main

let cli = CLI.parse(CommandLine.arguments)
if cli.help || cli.command == "help" {
    printHelp()
    exit(0)
}
if cli.command == "selftest" {
    exit(SelfTest.run())
}
if cli.command == "check" {
    let report = Checker.run(records: cli.records)
    for line in report.lines { print(line) }
    exit(0)
}
if cli.command == "note" {
    exit(NoteCommand.run(cli))
}

let allowed: Set<String> = ["discover", "scan", "locktest", "away"]
guard allowed.contains(cli.command) else {
    printHelp()
    exit(2)
}

let app = NSApplication.shared
let runtime = Runtime(cli: cli)
app.delegate = runtime
app.run()

