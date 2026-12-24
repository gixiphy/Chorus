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
            let noneWake = summarizeWake(none)
            let holdWake = summarizeWake(hold)
            let passed = none.count >= 3 && hold.count >= 3
                && noneLocked == none.count && holdLocked == hold.count
                && noneScreen == none.count && holdScreen == hold.count
                && !missingHuman
            if passed { anyPass = true }
            if passed && noneWake == "未喚醒" && holdWake == "未喚醒" {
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

    static func summarizeWake(_ trials: [LockTrial]) -> String {
        if trials.isEmpty { return "缺紀錄" }
        if trials.contains(where: { !$0.screensSlept }) { return "未熄屏" }
        if trials.contains(where: { $0.screensWoke == nil }) { return "未記錄" }
        if trials.allSatisfy({ $0.screensWoke == true }) { return "可喚醒" }
        if trials.allSatisfy({ $0.screensWoke == false }) { return "未喚醒" }
        return "結果不一致"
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

final class RecordLog: @unchecked Sendable {
    let url: URL
    private let handle: FileHandle

    init(directory: URL, name: String) throws {
        try FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true)
        url = directory.appendingPathComponent(name)
        FileManager.default.createFile(atPath: url.path, contents: nil)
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
        for file in files where file.pathExtension == "jsonl" {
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
                if let v = take() { cli.method = v }
            case "--assertion":
                if let v = take() { cli.assertion = v }
            case "--trial":
                if let v = take(), let n = Int(v) { cli.trial = n }
            case "--fi-lock-screen":
                cli.fiLockScreen = parseYesNo(take())
            case "--fi-login-visible":
                cli.fiLoginVisible = parseYesNo(take())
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
                   [--fi-lock-screen yes|no] [--fi-login-visible yes|no]
          away --fi-present --phone UUID --T N --W SEC --until ISO8601 [--method pmset|sac] [--scenario NAME]
          check [--records DIR]
          selftest
        鎖定測試只在 Fi 在場時執行。可用 pkill -x SpikeAwayLock 停止。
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
            if machine { anyPass = true }
            lines.append(
                "  \(file) 時長=\(fmt(duration))s 最大間隔=\(fmt(gap))s 心跳缺口=\(hbGap) 睡眠=\(slept) 機器部分=\(machine ? "符合" : "未符合")"
            )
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
            let result = evaluateReturn(scenario: scenario, header: header, packets: packets, rows: part)
            lines.append("  \(scenario)：\(result.detail)")
            if !result.ok { all = false }
        }
        if !any {
            return (["條件 2：缺紀錄"], false)
        }
        return (lines, all)
    }

    static func evaluateReturn(scenario: String, header: [String: Any], packets: [[String: Any]], rows: [[String: Any]]) -> (ok: Bool, detail: String) {
        let times = packets.compactMap { JSONL.double($0, "wall") }.sorted()
        if times.count < 2 {
            return (false, "封包不足")
        }
        var longestOff = 0.0
        var offStart: Double?
        var returnedWithin: Double?
        for i in 1..<times.count {
            let gap = times[i] - times[i - 1]
            if gap > longestOff {
                longestOff = gap
                offStart = times[i - 1]
                returnedWithin = gap
            }
        }
        let needOff = scenario == "cond2-reboot" ? SpikeLogic.cond2OffSeconds : 60.0
        if scenario == "cond2-sleep" {
            let startC = JSONL.double(header, "startedCont") ?? 0
            let startS = JSONL.double(header, "startedSusp") ?? 0
            let footer = rows.last { JSONL.string($0, "kind") == "footer" }
            let endC = footer.flatMap { JSONL.double($0, "cont") } ?? startC
            let endS = footer.flatMap { JSONL.double($0, "susp") } ?? startS
            let slept = SpikeLogic.macDidSleep(continuousElapsed: endC - startC, suspendingElapsed: endS - startS, slack: 30)
            if !slept {
                return (false, "時鐘差不足以證明睡過")
            }
        }
        let ok = longestOff >= needOff && (returnedWithin ?? 9999) <= SpikeLogic.cond2ReturnSeconds + longestOff
            && longestOff <= needOff + SpikeLogic.cond2ReturnSeconds
        _ = offStart
        return (ok, "最長斷訊=\(fmt(longestOff))s 識別碼=\(JSONL.string(header, "phone") ?? "")")
    }

    static func checkCond3(_ rows: [[String: Any]]) -> (lines: [String], passed: Bool) {
        let trialsRows = rows.filter { JSONL.string($0, "kind") == "locktest" }
        if trialsRows.isEmpty {
            return (["條件 3：缺紀錄"], false)
        }
        let trials: [SpikeLogic.LockTrial] = trialsRows.map { row in
            SpikeLogic.LockTrial(
                method: JSONL.string(row, "method") ?? "",
                assertion: JSONL.string(row, "assertion") ?? "",
                sessionLocked: JSONL.bool(row, "sessionLocked") ?? false,
                lockScreenAppeared: JSONL.bool(row, "fiLockScreen"),
                screensSlept: JSONL.bool(row, "screensSlept") ?? false,
                screensWoke: JSONL.bool(row, "screensWoke")
            )
        }
        let eval = SpikeLogic.evaluateCondition3(trials: trials)
        var lines = ["條件 3："]
        for m in eval.methods {
            lines.append(
                "  方法 \(m.method)：無 assertion 鎖定 \(m.noneLocked)/\(m.noneTotal) 鎖定畫面 \(m.noneLockScreen)/\(m.noneTotal) 喚醒 \(m.noneWake)；有 assertion 鎖定 \(m.holdLocked)/\(m.holdTotal) 鎖定畫面 \(m.holdLockScreen)/\(m.holdTotal) 喚醒 \(m.holdWake)；同一方法通過=\(m.passed)"
            )
            if m.missingHuman {
                lines.append("  方法 \(m.method) 缺 Fi 的鎖定畫面欄，不得判定通過")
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
        let leaves = rows.filter { JSONL.string($0, "kind") == "awayLock" }
        let seats = headers(rows, tool: "away").filter { (JSONL.string($0, "scenario") ?? "").hasPrefix("seat") }
        if leaves.isEmpty && seats.isEmpty {
            return (["條件 4：缺紀錄"], false)
        }
        var lines = ["條件 4："]
        var leaveOK = leaves.count >= 10
        if leaves.isEmpty {
            lines.append("  離開：缺紀錄")
            leaveOK = false
        } else {
            for (idx, row) in leaves.enumerated() {
                let lock = JSONL.double(row, "lockWall") ?? 0
                let t0 = JSONL.double(row, "t0") ?? 0
                let lastNear = JSONL.double(row, "lastNear") ?? 0
                let d0 = lock - t0
                let dNear = lock - lastNear
                let pass = SpikeLogic.lockDelayPasses(lockTime: lock, t0: t0)
                if !pass { leaveOK = false }
                lines.append(
                    "  離開 #\(idx + 1) 鎖定減最後輸入=\(fmt(d0))s 鎖定減 lastNear=\(fmt(dNear))s （通過與否只看前者 ≤ 15 秒）"
                )
            }
            if leaves.count < 10 {
                lines.append("  離開次數不足 10，缺紀錄")
                leaveOK = false
            }
        }
        var seatOK = seats.count >= 10
        var falseLocks = 0
        if seats.isEmpty {
            lines.append("  在座：缺紀錄")
            seatOK = false
        } else {
            for header in seats {
                let file = JSONL.string(header, "_file") ?? ""
                let part = fileRows(rows, file: file)
                let locks = part.filter { JSONL.string($0, "kind") == "awayLock" }.count
                falseLocks += locks
                lines.append("  在座 \(JSONL.string(header, "scenario") ?? file) 鎖定次數=\(locks)")
            }
            if seats.count < 10 {
                lines.append("  在座次數不足 10，缺紀錄")
                seatOK = false
            }
            if falseLocks > 0 { seatOK = false }
        }
        let passed = leaveOK && seatOK && leaves.count >= 10 && seats.count >= 10
        if !passed { lines.append("  條件 4 尚未符合") }
        return (lines, passed)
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
            let prevent = JSONL.bool(header, "preventIdleSleep") ?? false
            lines.append("  \(JSONL.string(header, "_file") ?? "") 阻止閒置睡眠=\(prevent)")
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
        try? FileManager.default.removeItem(at: emptyDir)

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
        heartbeat = Timer.scheduledTimer(withTimeInterval: 1.0, repeats: true) { _ in
            log.write([
                "kind": "heartbeat",
                "hidIdle": HIDIdle.seconds(),
                "sessionLocked": SessionLock.isLocked() as Any,
                "screensAsleep": Displays.allAsleep(),
            ])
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
        if !cli.ticksOnly && cli.phone == nil {
            fputs("scan 需要 --phone UUID（耗電可用 --ticks-only）\n", stderr)
            finish(2)
            return
        }
        startedWall = Clocks.wall()
        startedCont = Clocks.continuous()
        startedSusp = Clocks.suspending()
        let prevent = hold.acquire(type: Assertions.systemSleepType, name: "SpikeAwayLock scan prevent idle sleep")
        do {
            log = try makeLog(prefix: "scan")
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
        if cli.ticksOnly && cli.phone == nil {
            scheduleEnd(seconds: cli.seconds ?? 28800)
            return
        }
        guard let phone = cli.phone, let uuid = UUID(uuidString: phone) else {
            fputs("手機識別碼不是 UUID\n", stderr)
            finish(2)
            return
        }
        let radio = Radio()
        radio.target = uuid
        radio.active = cli.active
        radio.allowDuplicates = true
        radio.onPacket = { [weak self] id, rssi, _ in
            guard let self, id == uuid else { return }
            let now = Clocks.wall()
            if let t = self.cli.threshold, SpikeLogic.shouldUpdateLastNear(rssi: rssi, threshold: t) {
                self.lastNear = now
            }
            self.log?.write([
                "kind": "packet",
                "id": id.uuidString,
                "rssi": rssi,
                "lastNear": self.lastNear as Any,
            ])
        }
        self.radio = radio
        scheduleEnd(seconds: cli.seconds ?? 3600)
    }

    func startLockTest() {
        guard cli.fiPresent else {
            fputs("locktest 需要 --fi-present，且只在 Fi 在場時執行\n", stderr)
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
            if !slept {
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
                "fiLockScreen": self.cli.fiLockScreen as Any,
                "fiLoginVisible": self.cli.fiLoginVisible as Any,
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
        let locked = SessionLock.isLocked() ?? false
        if machine.lockedThisEpisode && !locked {
            let near = lastNear.map { Clocks.wall() - $0 < window } ?? false
            machine.sessionIsOpen(sawNearSinceOpen: near)
        }
        let now = Clocks.wall()
        let away = SpikeLogic.isAway(now: now, lastNear: lastNear, window: window)
        if machine.tryLock(isAway: away) {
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
                "lockMinusT0": lockWall - t0,
                "lockMinusLastNear": lastNear.map { lockWall - $0 } as Any,
                "sessionLocked": SessionLock.isLocked() as Any,
                "screensSlept": Displays.allAsleep(),
                "hidSource": "hidSystemState",
            ])
            if machine.lockCount >= 10 {
                finish(0)
            }
        }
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

let allowed: Set<String> = ["discover", "scan", "locktest", "away"]
guard allowed.contains(cli.command) else {
    printHelp()
    exit(2)
}

let app = NSApplication.shared
let runtime = Runtime(cli: cli)
app.delegate = runtime
app.run()

