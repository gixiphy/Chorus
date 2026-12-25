import AppKit
import ApplicationServices
import CoreGraphics
import Foundation

// 橫向視窗列 spike。只用公開 API，預設只移動自己開的視窗。
// 紀錄不寫視窗標題、螢幕 UUID、使用者名稱。

@main
enum SpikeWindowStrip {
    static func main() {
        let args = Array(CommandLine.arguments.dropFirst())
        let command = args.first ?? "help"
        do {
            switch command {
            case "helper":
                HelperApp.run()
            case "self-test":
                try SelfTest.run()
            case "check":
                try Checker.printConclusion(records: recordsDirectory(args))
            case "q1":
                try Runner.question1()
            case "q2":
                try Runner.question2()
            case "q3":
                try Runner.question3Agent()
            case "q4":
                try Runner.question4(fiPresent: args.contains("--fi-present"), bundleID: flag(args, "--bundle"))
            case "q5":
                try Runner.question5(fiPresent: args.contains("--fi-present"), bundleID: flag(args, "--bundle"))
            case "q6":
                try Runner.question6Machine()
            case "q6-trial":
                try Runner.parkDieAndCheck(
                    side: flag(args, "--side") ?? "",
                    trial: Int(flag(args, "--trial") ?? "") ?? 0,
                    screen: try Screens.mainVisible()
                )
            case "q6-check":
                try Runner.question6Check(
                    side: flag(args, "--side") ?? "",
                    helperPID: pid_t(Int32(flag(args, "--helper") ?? "") ?? 0),
                    parentPID: pid_t(Int32(flag(args, "--parent") ?? "") ?? 0),
                    trial: Int(flag(args, "--trial") ?? "") ?? 0
                )
            case "restore":
                try Runner.restore()
            case "run-agent":
                try Runner.runAgent()
            default:
                print("""
                spike-window-strip <command>
                  self-test | check | run-agent | restore
                  q1 | q2 | q3 | q4 | q5 | q6
                  q4/q5 --fi-present --bundle <bundle id>
                """)
            }
        } catch {
            fputs("error: \(error)\n", stderr)
            exit(1)
        }
    }
}

struct AXBox: @unchecked Sendable {
    let element: AXUIElement
}

enum SpikeError: Error, CustomStringConvertible {
    case message(String)
    var description: String {
        switch self {
        case .message(let text): text
        }
    }
}

func flag(_ args: [String], _ name: String) -> String? {
    guard let index = args.firstIndex(of: name), args.index(after: index) < args.endIndex else { return nil }
    return args[args.index(after: index)]
}

func recordsDirectory(_ args: [String]) -> URL {
    if let custom = flag(args, "--records") { return URL(fileURLWithPath: custom) }
    let root = URL(fileURLWithPath: #filePath).deletingLastPathComponent()
    return root.appendingPathComponent("records")
}

func spikeRoot() -> URL {
    URL(fileURLWithPath: #filePath).deletingLastPathComponent()
}

// MARK: - Records

struct ScreenLayout: Codable {
    var x: Double
    var y: Double
    var w: Double
    var h: Double
}

enum Recorder {
    static func meta() -> [String: Any] {
        let version = ProcessInfo.processInfo.operatingSystemVersion
        let build = sysctlString("kern.osversion")
        let screens: [[String: Double]] = NSScreen.screens.map { screen in
            let frame = screen.frame
            return [
                "x": Double(frame.origin.x),
                "y": Double(frame.origin.y),
                "w": Double(frame.width),
                "h": Double(frame.height),
            ]
        }
        return [
            "kind": "meta",
            "macos": "\(version.majorVersion).\(version.minorVersion).\(version.patchVersion)",
            "build": build,
            "screenCount": screens.count,
            "screens": screens,
            "t": Date().timeIntervalSince1970,
        ]
    }

    static func append(_ object: [String: Any], file: String) throws {
        let dir = spikeRoot().appendingPathComponent("records")
        try FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
        let url = dir.appendingPathComponent(file)
        var payload = object
        if payload["t"] == nil { payload["t"] = Date().timeIntervalSince1970 }
        let data = try JSONSerialization.data(withJSONObject: payload, options: [.sortedKeys])
        guard var line = String(data: data, encoding: .utf8) else {
            throw SpikeError.message("record encode failed")
        }
        line.append("\n")
        if FileManager.default.fileExists(atPath: url.path) {
            let handle = try FileHandle(forWritingTo: url)
            defer { try? handle.close() }
            try handle.seekToEnd()
            try handle.write(contentsOf: Data(line.utf8))
        } else {
            try line.write(to: url, atomically: true, encoding: .utf8)
        }
    }
}

func sysctlString(_ name: String) -> String {
    var size = 0
    sysctlbyname(name, nil, &size, nil, 0)
    var buffer = [CChar](repeating: 0, count: size)
    sysctlbyname(name, &buffer, &size, nil, 0)
    let bytes = buffer.prefix { $0 != 0 }.map { UInt8(bitPattern: $0) }
    return String(decoding: bytes, as: UTF8.self)
}

// MARK: - Geometry and AX

struct Frame: Equatable {
    var x: Double
    var y: Double
    var w: Double
    var h: Double
    var maxX: Double { x + w }
    var maxY: Double { y + h }
}

enum Screens {
    static func primaryHeight() -> Double {
        Double(CGDisplayBounds(CGMainDisplayID()).height)
    }

    /// AppKit 左下原點轉成 AX 左上原點。
    static func axVisibleFrames() -> [Frame] {
        let primary = primaryHeight()
        return NSScreen.screens.map { screen in
            let visible = screen.visibleFrame
            return Frame(
                x: Double(visible.origin.x),
                y: primary - Double(visible.origin.y) - Double(visible.height),
                w: Double(visible.width),
                h: Double(visible.height)
            )
        }
    }

    static func mainVisible() throws -> Frame {
        guard let first = axVisibleFrames().first else { throw SpikeError.message("no screen") }
        return first
    }
}

enum AX {
    static func requireTrust() throws {
        if !AXIsProcessTrusted() { throw SpikeError.message("需要輔助使用權限") }
    }

    static func windows(pid: pid_t) -> [AXUIElement] {
        let app = AXUIElementCreateApplication(pid)
        var value: CFTypeRef?
        let status = AXUIElementCopyAttributeValue(app, kAXWindowsAttribute as CFString, &value)
        if status == .success, let windows = value as? [AXUIElement], !windows.isEmpty {
            return windows
        }
        // 未打包的測試行程有時 AXWindows 是空的，但 AXMainWindow 與畫面座標仍讀得到。
        return windowsFromScreen(pid: pid)
    }

    /// 用公開的座標命中找回視窗。不讀標題。
    static func windowsFromScreen(pid: pid_t) -> [AXUIElement] {
        let info = CGWindowListCopyWindowInfo([.optionAll, .excludeDesktopElements], kCGNullWindowID) as? [[String: Any]] ?? []
        var found: [AXUIElement] = []
        var seen = Set<String>()
        for item in info {
            guard (item[kCGWindowOwnerPID as String] as? pid_t) == pid,
                  (item[kCGWindowLayer as String] as? Int) == 0,
                  let bounds = item[kCGWindowBounds as String] as? NSDictionary,
                  let x = number(bounds["X"]), let y = number(bounds["Y"]),
                  let w = number(bounds["Width"]), let h = number(bounds["Height"]),
                  w > 40, h > 40
            else { continue }
            let system = AXUIElementCreateSystemWide()
            var hit: AXUIElement?
            guard AXUIElementCopyElementAtPosition(system, Float(x + w / 2), Float(y + h / 2), &hit) == .success,
                  let hit
            else { continue }
            var hitPID: pid_t = 0
            AXUIElementGetPid(hit, &hitPID)
            guard hitPID == pid else { continue }
            let window = owningWindow(hit)
            guard let frame = frame(of: window) else { continue }
            let key = "\(Int(frame.x)):\(Int(frame.y)):\(Int(frame.w)):\(Int(frame.h))"
            if seen.insert(key).inserted { found.append(window) }
        }
        return found
    }

    static func number(_ value: Any?) -> Double? {
        if let value = value as? Double { return value }
        if let value = value as? NSNumber { return value.doubleValue }
        return nil
    }

    static func owningWindow(_ element: AXUIElement) -> AXUIElement {
        var role: CFTypeRef?
        if AXUIElementCopyAttributeValue(element, kAXRoleAttribute as CFString, &role) == .success,
           (role as? String) == (kAXWindowRole as String) {
            return element
        }
        var window: CFTypeRef?
        if AXUIElementCopyAttributeValue(element, kAXWindowAttribute as CFString, &window) == .success,
           let window, CFGetTypeID(window) == AXUIElementGetTypeID() {
            return unsafeDowncast(window, to: AXUIElement.self)
        }
        return element
    }

    static func frame(of window: AXUIElement) -> Frame? {
        var posValue: CFTypeRef?
        var sizeValue: CFTypeRef?
        guard AXUIElementCopyAttributeValue(window, kAXPositionAttribute as CFString, &posValue) == .success,
              AXUIElementCopyAttributeValue(window, kAXSizeAttribute as CFString, &sizeValue) == .success,
              let posValue, let sizeValue
        else { return nil }
        var point = CGPoint.zero
        var size = CGSize.zero
        guard AXValueGetValue(posValue as! AXValue, .cgPoint, &point),
              AXValueGetValue(sizeValue as! AXValue, .cgSize, &size)
        else { return nil }
        return Frame(x: Double(point.x), y: Double(point.y), w: Double(size.width), h: Double(size.height))
    }

    static func setPosition(_ window: AXUIElement, x: Double, y: Double) -> Bool {
        var point = CGPoint(x: x, y: y)
        guard let value = AXValueCreate(.cgPoint, &point) else { return false }
        return AXUIElementSetAttributeValue(window, kAXPositionAttribute as CFString, value) == .success
    }

    static func setFullScreen(_ window: AXUIElement, _ enabled: Bool) -> Bool {
        let value: CFBoolean = enabled ? kCFBooleanTrue : kCFBooleanFalse
        return AXUIElementSetAttributeValue(window, "AXFullScreen" as CFString, value) == .success
    }

    static func isFullScreen(_ window: AXUIElement) -> Bool {
        var value: CFTypeRef?
        guard AXUIElementCopyAttributeValue(window, "AXFullScreen" as CFString, &value) == .success else { return false }
        return (value as? Bool) ?? false
    }

    static func hitPID(x: Double, y: Double) -> pid_t? {
        let system = AXUIElementCreateSystemWide()
        var hit: AXUIElement?
        guard AXUIElementCopyElementAtPosition(system, Float(x), Float(y), &hit) == .success, let hit else { return nil }
        var pid: pid_t = 0
        AXUIElementGetPid(hit, &pid)
        return pid
    }
}

enum WindowList {
    static func onScreen(pid: pid_t) -> Bool {
        windowCount(pid: pid) > 0
    }
}

func windowCount(pid: pid_t) -> Int {
    let info = CGWindowListCopyWindowInfo([.optionAll, .excludeDesktopElements], kCGNullWindowID) as? [[String: Any]] ?? []
    return info.filter { ($0[kCGWindowOwnerPID as String] as? pid_t) == pid && ($0[kCGWindowLayer as String] as? Int) == 0 }.count
}

func parkedFrame(pid: pid_t, side: String, screen: Frame) -> Frame? {
    let frames = cgFrames(pid: pid)
    let parked = frames.filter { frame in
        let exposed = side == "left" ? frame.maxX - screen.x : (screen.x + screen.w) - frame.x
        return exposed >= 1 && exposed <= 80
    }
    return parked.first
}

func cgFrames(pid: pid_t) -> [Frame] {
    let info = CGWindowListCopyWindowInfo([.optionAll, .excludeDesktopElements], kCGNullWindowID) as? [[String: Any]] ?? []
    var frames: [Frame] = []
    for item in info where (item[kCGWindowOwnerPID as String] as? pid_t) == pid {
        guard (item[kCGWindowLayer as String] as? Int) == 0,
              let bounds = item[kCGWindowBounds as String] as? NSDictionary,
              let x = AX.number(bounds["X"]), let y = AX.number(bounds["Y"]),
              let w = AX.number(bounds["Width"]), let h = AX.number(bounds["Height"]),
              w > 40, h > 40
        else { continue }
        frames.append(Frame(x: x, y: y, w: w, h: h))
    }
    return frames
}

func cgFrame(pid: pid_t) -> Frame? {
    let info = CGWindowListCopyWindowInfo([.optionAll, .excludeDesktopElements], kCGNullWindowID) as? [[String: Any]] ?? []
    for item in info where (item[kCGWindowOwnerPID as String] as? pid_t) == pid {
        guard (item[kCGWindowLayer as String] as? Int) == 0,
              let bounds = item[kCGWindowBounds as String] as? NSDictionary,
              let x = AX.number(bounds["X"]), let y = AX.number(bounds["Y"]),
              let w = AX.number(bounds["Width"]), let h = AX.number(bounds["Height"])
        else { continue }
        return Frame(x: x, y: y, w: w, h: h)
    }
    return nil
}

func mainWindow(pid: pid_t) -> AXUIElement? {
    let app = AXUIElementCreateApplication(pid)
    var value: CFTypeRef?
    guard AXUIElementCopyAttributeValue(app, kAXMainWindowAttribute as CFString, &value) == .success,
          let value, CFGetTypeID(value) == AXUIElementGetTypeID()
    else { return nil }
    return unsafeDowncast(value, to: AXUIElement.self)
}

func mainWindowFrame(pid: pid_t) -> Frame? {
    guard let window = mainWindow(pid: pid) else { return nil }
    return AX.frame(of: window)
}

// MARK: - Own windows

enum OwnWindows {
    static let helperBundle = "local.spike.windowstrip.helper"

    static func launchHelper() throws -> HelperClient {
        let exe = URL(fileURLWithPath: CommandLine.arguments[0]).standardizedFileURL
        let process = Process()
        process.executableURL = exe
        process.arguments = ["helper"]
        let stdin = Pipe()
        let stdout = Pipe()
        process.standardInput = stdin
        process.standardOutput = stdout
        process.standardError = FileHandle.nullDevice
        try process.run()
        let client = HelperClient(
            process: process,
            input: stdin.fileHandleForWriting,
            output: stdout.fileHandleForReading
        )
        let deadline = Date().addingTimeInterval(8)
        while Date() < deadline {
            if let frames = try? client.frames(), frames.count >= 6 { return client }
            Thread.sleep(forTimeInterval: 0.1)
        }
        client.stop()
        throw SpikeError.message("helper windows did not appear")
    }

    static func launchTextEdit() throws -> (pid: pid_t, file: URL, preexisting: Set<pid_t>) {
        let preexisting = Set(NSRunningApplication.runningApplications(withBundleIdentifier: "com.apple.TextEdit").map(\.processIdentifier))
        let file = FileManager.default.temporaryDirectory.appendingPathComponent("spike-window-strip-\(UUID().uuidString).txt")
        try "spike\n".write(to: file, atomically: true, encoding: .utf8)
        let process = Process()
        process.executableURL = URL(fileURLWithPath: "/usr/bin/open")
        process.arguments = ["-n", "-a", "TextEdit", file.path]
        try process.run()
        process.waitUntilExit()
        let deadline = Date().addingTimeInterval(8)
        while Date() < deadline {
            let now = NSRunningApplication.runningApplications(withBundleIdentifier: "com.apple.TextEdit")
            if let fresh = now.first(where: { !preexisting.contains($0.processIdentifier) }) {
                let windows = AX.windows(pid: fresh.processIdentifier)
                if !windows.isEmpty { return (fresh.processIdentifier, file, preexisting) }
            }
            Thread.sleep(forTimeInterval: 0.1)
        }
        throw SpikeError.message("TextEdit instance did not appear")
    }

    static func quitTextEdit(pid: pid_t, file: URL, preexisting: Set<pid_t>) {
        if !preexisting.contains(pid) {
            NSRunningApplication(processIdentifier: pid)?.terminate()
        }
        try? FileManager.default.removeItem(at: file)
    }

    static func stop(_ process: Process) {
        if process.isRunning { process.terminate() }
        let deadline = Date().addingTimeInterval(3)
        while process.isRunning && Date() < deadline {
            Thread.sleep(forTimeInterval: 0.05)
        }
        if process.isRunning { kill(process.processIdentifier, SIGKILL) }
    }
}

@MainActor
final class HelperDelegate: NSObject, NSApplicationDelegate {
    var windows: [NSWindow] = []
    var timer: Timer?
    var refillEnabled = true

    func applicationDidFinishLaunching(_ notification: Notification) {
        refill()
        timer = Timer.scheduledTimer(withTimeInterval: 0.2, repeats: true) { [weak self] _ in
            MainActor.assumeIsolated {
                self?.refill()
            }
        }
        Thread.detachNewThread {
            HelperDelegate.readCommands()
        }
    }

    func refill() {
        guard refillEnabled else { return }
        windows.removeAll { !$0.isVisible }
        while windows.count < 6 {
            let index = windows.count
            let window = NSWindow(
                contentRect: NSRect(x: 80 + index * 24, y: 120 + index * 18, width: 360, height: 220),
                styleMask: [.titled, .closable, .resizable],
                backing: .buffered,
                defer: false
            )
            window.title = "spike-\(index)"
            window.isReleasedWhenClosed = false
            window.orderFrontRegardless()
            windows.append(window)
        }
    }

    nonisolated static func readCommands() {
        while let line = readLine() {
            let parts = line.split(separator: " ").map(String.init)
            let reply = DispatchQueue.main.sync {
                MainActor.assumeIsolated {
                    HelperDelegate.shared?.handle(parts) ?? "ERR no-delegate"
                }
            }
            print(reply)
            fflush(stdout)
            if parts.first == "QUIT" {
                DispatchQueue.main.async { NSApp.terminate(nil) }
                break
            }
        }
        // 父行程被 SIGKILL 時 stdin 會結束。測試視窗要留著，讓新行程檢查窄邊。
    }

    static var shared: HelperDelegate?

    func handle(_ parts: [String]) -> String {
        guard let command = parts.first else { return "ERR empty" }
        switch command {
        case "FRAMES":
            windows.removeAll { !$0.isVisible }
            let frames = windows.enumerated().map { index, window -> String in
                let frame = window.frame
                let primary = Double(CGDisplayBounds(CGMainDisplayID()).height)
                let axY = primary - Double(frame.origin.y) - Double(frame.height)
                return "\(index),\(frame.origin.x),\(axY),\(frame.width),\(frame.height)"
            }
            return "OK " + frames.joined(separator: ";")
        case "MOVE":
            guard parts.count == 4, let index = Int(parts[1]), let x = Double(parts[2]), let y = Double(parts[3]),
                  windows.indices.contains(index)
            else { return "ERR move" }
            let window = windows[index]
            let primary = Double(CGDisplayBounds(CGMainDisplayID()).height)
            let appKitY = primary - y - Double(window.frame.height)
            window.setFrameOrigin(NSPoint(x: x, y: appKitY))
            window.orderFrontRegardless()
            return "OK"
        case "CLOSE":
            guard parts.count == 2, let index = Int(parts[1]), windows.indices.contains(index) else { return "ERR close" }
            windows[index].close()
            windows.remove(at: index)
            return "OK"
        case "FULL":
            guard parts.count == 3, let index = Int(parts[1]), windows.indices.contains(index) else { return "ERR full" }
            let want = parts[2] == "1"
            let window = windows[index]
            let isFull = window.styleMask.contains(.fullScreen)
            if want != isFull { window.toggleFullScreen(nil) }
            return "OK"
        case "ISFULL":
            guard parts.count == 2, let index = Int(parts[1]), windows.indices.contains(index) else { return "ERR isfull" }
            return windows[index].styleMask.contains(.fullScreen) ? "OK 1" : "OK 0"
        case "QUIT":
            refillEnabled = false
            return "OK"
        default:
            return "ERR unknown"
        }
    }
}

enum HelperApp {
    @MainActor
    static func run() {
        let app = NSApplication.shared
        let delegate = HelperDelegate()
        HelperDelegate.shared = delegate
        app.delegate = delegate
        app.setActivationPolicy(.accessory)
        app.run()
    }
}

final class HelperClient: @unchecked Sendable {
    let process: Process
    private let input: FileHandle
    private let output: FileHandle
    private let lock = NSLock()
    private var buffer = Data()

    init(process: Process, input: FileHandle, output: FileHandle) {
        self.process = process
        self.input = input
        self.output = output
    }

    var pid: pid_t { process.processIdentifier }

    func command(_ line: String) throws -> String {
        lock.lock()
        defer { lock.unlock() }
        try input.write(contentsOf: Data((line + "\n").utf8))
        while true {
            if let range = buffer.range(of: Data([0x0A])) {
                let lineData = buffer.subdata(in: buffer.startIndex..<range.lowerBound)
                buffer.removeSubrange(buffer.startIndex..<range.upperBound)
                return String(data: lineData, encoding: .utf8) ?? ""
            }
            let chunk = output.availableData
            if chunk.isEmpty { throw SpikeError.message("helper closed") }
            buffer.append(chunk)
        }
    }

    func frames() throws -> [Frame] {
        let reply = try command("FRAMES")
        guard reply.hasPrefix("OK ") else { throw SpikeError.message(reply) }
        let body = String(reply.dropFirst(3))
        if body.isEmpty { return [] }
        return try body.split(separator: ";").map { item in
            let bits = item.split(separator: ",").compactMap { Double($0) }
            guard bits.count == 5 else { throw SpikeError.message("bad frame") }
            return Frame(x: bits[1], y: bits[2], w: bits[3], h: bits[4])
        }
    }

    func move(_ index: Int, x: Double, y: Double) throws {
        let reply = try command("MOVE \(index) \(x) \(y)")
        guard reply == "OK" else { throw SpikeError.message(reply) }
    }

    func stop() {
        _ = try? command("QUIT")
        let deadline = Date().addingTimeInterval(2)
        while process.isRunning && Date() < deadline { Thread.sleep(forTimeInterval: 0.05) }
        if process.isRunning { kill(process.processIdentifier, SIGTERM) }
    }
}

// MARK: - Questions

enum Runner {
    static let recordFile = "agent-\(stamp()).jsonl"

    static func stamp() -> String {
        let formatter = ISO8601DateFormatter()
        formatter.formatOptions = [.withInternetDateTime]
        return formatter.string(from: Date()).replacingOccurrences(of: ":", with: "")
    }

    static func runAgent() throws {
        try AX.requireTrust()
        try Recorder.append(Recorder.meta(), file: recordFile)
        try question2()
        try question1()
        try question3Agent()
        try question4(fiPresent: false, bundleID: nil)
        try question5(fiPresent: false, bundleID: nil)
        try question6Machine()
        try Recorder.append([
            "kind": "note",
            "text": "Fi items left unrecorded: q3 spaces, q6 drag, cursor q4/q5",
        ], file: recordFile)
    }

    static func question2() throws {
        let count = NSScreen.screens.count
        if count < 2 {
            try Recorder.append([
                "kind": "q2",
                "status": "unconfirmed",
                "reason": "沒有外接螢幕",
                "screenCount": count,
            ], file: recordFile)
            print("q2 unconfirmed: 沒有外接螢幕")
            return
        }
        try Recorder.append([
            "kind": "q2",
            "status": "unconfirmed",
            "reason": "多螢幕排列需 Fi 在場",
            "screenCount": count,
        ], file: recordFile)
    }

    static func question1() throws {
        try AX.requireTrust()
        let screen = try Screens.mainVisible()
        let helper = try OwnWindows.launchHelper()
        defer { helper.stop() }
        try parkHelper(helper, screen: screen)

        let text = try OwnWindows.launchTextEdit()
        defer { OwnWindows.quitTextEdit(pid: text.pid, file: text.file, preexisting: text.preexisting) }
        try parkAndSample(label: "textedit", pid: text.pid, screen: screen)
    }

    static func parkHelper(_ helper: HelperClient, screen: Frame) throws {
        let originals = try helper.frames()
        guard let original = originals.first else { throw SpikeError.message("no helper window") }
        defer { try? helper.move(0, x: original.x, y: original.y) }
        for side in ["left", "right"] {
            let targetX = side == "left" ? screen.x - (original.w - 40) : screen.x + screen.w - 40
            do {
                try helper.move(0, x: targetX, y: original.y)
            } catch {
                try Recorder.append(q1Record(label: "test", side: side, samples: [], pass: false, reason: "write failed"), file: recordFile)
                continue
            }
            var samples: [[String: Double]] = []
            var previous: Frame?
            var maxMove = 0.0
            let marks = [0.0, 1.0, 5.0, 30.0]
            let start = Date()
            for mark in marks {
                let wait = mark - Date().timeIntervalSince(start)
                if wait > 0 { Thread.sleep(forTimeInterval: wait) }
                switchFront(pid: helper.pid)
                guard let now = try helper.frames().first else { break }
                let exposed = side == "left" ? now.maxX - screen.x : (screen.x + screen.w) - now.x
                samples.append(["t": mark, "exposed": exposed, "x": now.x, "y": now.y])
                if let previous {
                    maxMove = max(maxMove, abs(now.x - previous.x), abs(now.y - previous.y))
                }
                previous = now
            }
            let exposedOK = samples.count == 4 && samples.allSatisfy { sample in
                let exposed = sample["exposed"] ?? -1
                return exposed >= 1 && exposed <= 80
            }
            let pass = exposedOK && maxMove <= 2
            try Recorder.append(
                q1Record(label: "test", side: side, samples: samples, pass: pass, reason: pass ? "ok" : "bounds or drift", maxMove: maxMove),
                file: recordFile
            )
            print("q1 test \(side) pass=\(pass) maxMove=\(maxMove)")
        }
    }

    static func parkAndSample(label: String, pid: pid_t, screen: Frame) throws {
        guard let window = AX.windows(pid: pid).first, let original = AX.frame(of: window) else {
            throw SpikeError.message("no window for \(label)")
        }
        defer { _ = AX.setPosition(window, x: original.x, y: original.y) }
        for side in ["left", "right"] {
            let targetX = side == "left" ? screen.x - (original.w - 40) : screen.x + screen.w - 40
            guard AX.setPosition(window, x: targetX, y: original.y) else {
                try Recorder.append(q1Record(label: label, side: side, samples: [], pass: false, reason: "write failed"), file: recordFile)
                continue
            }
            var samples: [[String: Double]] = []
            var previous: Frame?
            var maxMove = 0.0
            let marks = [0.0, 1.0, 5.0, 30.0]
            let start = Date()
            for mark in marks {
                let wait = mark - Date().timeIntervalSince(start)
                if wait > 0 { Thread.sleep(forTimeInterval: wait) }
                switchFront(pid: pid)
                guard let now = AX.frame(of: window) else { break }
                let exposed = side == "left" ? now.maxX - screen.x : (screen.x + screen.w) - now.x
                samples.append(["t": mark, "exposed": exposed, "x": now.x, "y": now.y])
                if let previous {
                    maxMove = max(maxMove, abs(now.x - previous.x), abs(now.y - previous.y))
                }
                previous = now
            }
            let exposedOK = samples.count == 4 && samples.allSatisfy { sample in
                let exposed = sample["exposed"] ?? -1
                return exposed >= 1 && exposed <= 80
            }
            let pass = exposedOK && maxMove <= 2
            try Recorder.append(
                q1Record(label: label, side: side, samples: samples, pass: pass, reason: pass ? "ok" : "bounds or drift", maxMove: maxMove),
                file: recordFile
            )
            print("q1 \(label) \(side) pass=\(pass) maxMove=\(maxMove)")
        }
    }

    static func q1Record(label: String, side: String, samples: [[String: Double]], pass: Bool, reason: String, maxMove: Double = 0) -> [String: Any] {
        [
            "kind": "q1",
            "app": label,
            "side": side,
            "samples": samples,
            "maxMove": maxMove,
            "pass": pass,
            "reason": reason,
        ]
    }

    static func switchFront(pid: pid_t) {
        NSRunningApplication(processIdentifier: pid)?.activate()
        NSRunningApplication.runningApplications(withBundleIdentifier: "com.apple.finder").first?.activate()
        NSRunningApplication(processIdentifier: pid)?.activate()
    }

    static func question3Agent() throws {
        try AX.requireTrust()
        let helper = try OwnWindows.launchHelper()
        defer { helper.stop() }
        let entered = (try? helper.command("FULL 0 1")) == "OK"
        Thread.sleep(forTimeInterval: 1.2)
        let full = (try? helper.command("ISFULL 0")) == "OK 1"
        let onScreenDuring = windowCount(pid: helper.pid) > 0
        let left = (try? helper.command("FULL 0 0")) == "OK"
        Thread.sleep(forTimeInterval: 1.2)
        let after = (try? helper.command("ISFULL 0")) == "OK 1"
        // 全螢幕進出不能代替 Fi 在兩個普通 Space 之間來回。這題的人工段保持缺紀錄。
        let agentOK = entered && full && left && !after
        try Recorder.append([
            "kind": "q3",
            "phase": "fullscreen",
            "status": agentOK ? "agent-tried" : "unconfirmed",
            "entered": entered,
            "fullscreen": full,
            "onscreenDuring": onScreenDuring,
            "leftFullscreen": left && !after,
            "reason": agentOK ? "全螢幕進出已試，普通 Space 需 Fi" : "全螢幕公開屬性未能完成",
        ], file: recordFile)
        try Recorder.append([
            "kind": "q3",
            "phase": "spaces",
            "status": "unconfirmed",
            "reason": "需要 Fi 在兩個普通 Space 間來回 3 次",
        ], file: recordFile)
        print("q3 agent fullscreen tried=\(agentOK); spaces unconfirmed")
    }

    static func question4(fiPresent: Bool, bundleID: String?) throws {
        try AX.requireTrust()
        if let bundleID {
            guard fiPresent else { throw SpikeError.message("真實 App 需要 --fi-present") }
            try measureMoves(label: bundleID, pid: try pidForExternal(bundleID), restore: true)
            return
        }
        let helper = try OwnWindows.launchHelper()
        defer { helper.stop() }
        try measureHelperMoves(helper)
        let text = try OwnWindows.launchTextEdit()
        defer { OwnWindows.quitTextEdit(pid: text.pid, file: text.file, preexisting: text.preexisting) }
        try measureMoves(label: "textedit", pid: text.pid, restore: true)
        try Recorder.append([
            "kind": "q4",
            "app": "cursor",
            "status": "unconfirmed",
            "reason": "Electron 需 Fi 在場",
        ], file: recordFile)
    }

    static func measureHelperMoves(_ helper: HelperClient) throws {
        let originals = try helper.frames()
        guard originals.count >= 6 else { throw SpikeError.message("helper needs 6 windows") }
        defer {
            for (index, frame) in originals.enumerated() {
                try? helper.move(index, x: frame.x, y: frame.y)
            }
        }
        var samples: [Double] = []
        for round in 0..<30 {
            let dx = Double((round % 2) * 8)
            let started = Date()
            for (index, frame) in originals.enumerated() {
                try helper.move(index, x: frame.x + dx, y: frame.y)
            }
            samples.append(Date().timeIntervalSince(started) * 1000)
        }
        let sorted = samples.sorted()
        let median = sorted[sorted.count / 2]
        let p95 = sorted[min(sorted.count - 1, Int(Double(sorted.count - 1) * 0.95))]
        let maxValue = sorted.last ?? 0
        try Recorder.append([
            "kind": "q4",
            "app": "test",
            "mode": "serial",
            "rounds": 30,
            "medianMs": median,
            "p95Ms": p95,
            "maxMs": maxValue,
            "status": "recorded",
        ], file: recordFile)
        try Recorder.append([
            "kind": "q4",
            "app": "test",
            "mode": "parallel",
            "status": "unconfirmed",
            "reason": "測試行程用單一連線收指令，沒有做成依視窗並行寫入",
        ], file: recordFile)
        print("q4 test serial median=\(median) p95=\(p95) max=\(maxValue); parallel unconfirmed")
    }

    static func measureMoves(label: String, pid: pid_t, restore: Bool) throws {
        let windows = Array(AX.windows(pid: pid).prefix(6))
        guard windows.count >= 1 else { throw SpikeError.message("no windows for \(label)") }
        let originals = windows.compactMap { AX.frame(of: $0) }
        guard originals.count == windows.count else { throw SpikeError.message("cannot read frames") }
        if restore { try saveRestore(pid: pid, frames: originals) }
        defer {
            if restore {
                for (window, frame) in zip(windows, originals) {
                    _ = AX.setPosition(window, x: frame.x, y: frame.y)
                }
            }
        }
        for mode in ["serial", "parallel"] {
            var samples: [Double] = []
            for round in 0..<30 {
                let dx = Double((round % 2) * 8)
                let started = Date()
                if mode == "serial" {
                    for (window, frame) in zip(windows, originals) {
                        _ = AX.setPosition(window, x: frame.x + dx, y: frame.y)
                    }
                } else {
                    let group = DispatchGroup()
                    for (window, frame) in zip(windows, originals) {
                        let box = AXBox(element: window)
                        group.enter()
                        DispatchQueue.global().async {
                            _ = AX.setPosition(box.element, x: frame.x + dx, y: frame.y)
                            group.leave()
                        }
                    }
                    group.wait()
                }
                samples.append(Date().timeIntervalSince(started) * 1000)
            }
            let sorted = samples.sorted()
            let median = sorted[sorted.count / 2]
            let p95 = sorted[min(sorted.count - 1, Int(Double(sorted.count - 1) * 0.95))]
            let maxValue = sorted.last ?? 0
            try Recorder.append([
                "kind": "q4",
                "app": label,
                "mode": mode,
                "rounds": 30,
                "medianMs": median,
                "p95Ms": p95,
                "maxMs": maxValue,
                "status": "recorded",
            ], file: recordFile)
            print("q4 \(label) \(mode) median=\(median) p95=\(p95) max=\(maxValue)")
        }
    }

    static func question5(fiPresent: Bool, bundleID: String?) throws {
        try AX.requireTrust()
        if let bundleID {
            guard fiPresent else { throw SpikeError.message("真實 App 需要 --fi-present") }
            try Recorder.append([
                "kind": "q5",
                "app": bundleID,
                "status": "unconfirmed",
                "reason": "外部 App 的開關窗需 Fi 操作，代理不代做",
            ], file: recordFile)
            return
        }
        try observeOpenClose(label: "test")
        try Recorder.append([
            "kind": "q5",
            "app": "textedit",
            "status": "unconfirmed",
            "reason": "不開關使用者的 TextEdit 文件；本輪只測自己的測試視窗",
        ], file: recordFile)
        try Recorder.append([
            "kind": "q5",
            "app": "cursor",
            "status": "unconfirmed",
            "reason": "Electron 需 Fi 在場",
        ], file: recordFile)
    }

    static func observeOpenClose(label: String) throws {
        let helper = try OwnWindows.launchHelper()
        defer { helper.stop() }
        let observer = WindowObserver(pid: helper.pid)
        let observerStarted = (try? observer.start()) != nil
        defer { observer.stop() }
        var createHits = 0
        var destroyHits = 0
        var pollCreate = 0
        var pollDestroy = 0
        var createDelays: [Double] = []
        var destroyDelays: [Double] = []
        for _ in 0..<10 {
            let before = (try? helper.frames().count) ?? 0
            observer.reset()
            let opened = Date()
            _ = try? helper.command("CLOSE 0")
            let sawDestroy = observerStarted && observer.wait(kind: .destroy, timeout: 2)
            if sawDestroy {
                destroyHits += 1
                destroyDelays.append(Date().timeIntervalSince(opened) * 1000)
            }
            let destroyDeadline = Date().addingTimeInterval(1)
            while Date() < destroyDeadline {
                if ((try? helper.frames().count) ?? before) < before { pollDestroy += 1; break }
                Thread.sleep(forTimeInterval: 0.1)
            }
            let reopenDeadline = Date().addingTimeInterval(3)
            while Date() < reopenDeadline {
                if ((try? helper.frames().count) ?? 0) >= before {
                    pollCreate += 1
                    if observer.created {
                        createHits += 1
                        createDelays.append(Date().timeIntervalSince(opened) * 1000)
                    }
                    break
                }
                Thread.sleep(forTimeInterval: 0.1)
            }
        }
        let pass = observerStarted && createHits == 10 && destroyHits == 10
        try Recorder.append([
            "kind": "q5",
            "app": label,
            "create": "\(createHits)/10",
            "destroy": "\(destroyHits)/10",
            "pollCreate": "\(pollCreate)/10",
            "pollDestroy": "\(pollDestroy)/10",
            "observerStarted": observerStarted,
            "createDelayMs": createDelays,
            "destroyDelayMs": destroyDelays,
            "pollMs": 100,
            "status": pass ? "pass" : "fail",
        ], file: recordFile)
        print("q5 \(label) observer create \(createHits)/10 destroy \(destroyHits)/10 poll \(pollCreate)/10 \(pollDestroy)/10")
    }

    static func question6Machine() throws {
        try AX.requireTrust()
        let screen = try Screens.mainVisible()
        for side in ["left", "right"] {
            for trial in 1...3 {
                let child = Process()
                child.executableURL = URL(fileURLWithPath: CommandLine.arguments[0]).standardizedFileURL
                child.arguments = ["q6-trial", "--side", side, "--trial", String(trial)]
                try child.run()
                child.waitUntilExit()
                // 子行程停放後自殺，結束碼不代表檢查結果。結果只看紀錄。
                _ = screen
            }
        }
        try Recorder.append([
            "kind": "q6",
            "phase": "fi-drag",
            "status": "unconfirmed",
            "reason": "需要 Fi 用滑鼠把左右窄邊各拖回一次",
        ], file: recordFile)
    }

    static func parkDieAndCheck(side: String, trial: Int, screen: Frame) throws {
        let helper = try OwnWindows.launchHelper()
        defer { helper.stop() }
        let originals = try helper.frames()
        guard let original = originals.first else { throw SpikeError.message("q6 no window") }
        let targetX = side == "left" ? screen.x - (original.w - 40) : screen.x + screen.w - 40
        try helper.move(0, x: targetX, y: original.y)
        let child = Process()
        child.executableURL = URL(fileURLWithPath: CommandLine.arguments[0]).standardizedFileURL
        child.arguments = [
            "q6-check", "--side", side, "--helper", String(helper.pid),
            "--parent", String(getpid()), "--trial", String(trial),
        ]
        try child.run()
        // 停放完成後對工具自己送 SIGKILL。檢查由已啟動的新行程接手。
        kill(getpid(), SIGKILL)
    }

    static func question6Check(side: String, helperPID: pid_t, parentPID: pid_t, trial: Int) throws {
        let deadline = Date().addingTimeInterval(5)
        while Date() < deadline && kill(parentPID, 0) == 0 {
            Thread.sleep(forTimeInterval: 0.05)
        }
        let parentGone = kill(parentPID, 0) != 0
        let screen = try Screens.mainVisible()
        let after = parkedFrame(pid: helperPID, side: side, screen: screen) ?? mainWindowFrame(pid: helperPID) ?? cgFrame(pid: helperPID)
        let exposed: Double
        if let after {
            exposed = side == "left" ? after.maxX - screen.x : (screen.x + screen.w) - after.x
        } else {
            exposed = -1
        }
        let probeX = side == "left" ? screen.x + 8 : screen.x + screen.w - 8
        let probeY = (after?.y ?? 40) + 12
        let hit = AX.hitPID(x: probeX, y: probeY)
        var writable = false
        if let after, let window = mainWindow(pid: helperPID) {
            writable = AX.setPosition(window, x: after.x + (side == "left" ? 1 : -1), y: after.y)
            _ = AX.setPosition(window, x: after.x, y: after.y)
        }
        let pass = parentGone && exposed >= 1 && exposed <= 80 && hit == helperPID && writable
        let line: [String: Any] = [
            "kind": "q6",
            "phase": "machine",
            "side": side,
            "trial": trial,
            "parentKilled": parentGone,
            "exposed": exposed,
            "hitSame": hit == helperPID,
            "writable": writable,
            "pass": pass,
            "t": Date().timeIntervalSince1970,
        ]
        let url = spikeRoot().appendingPathComponent("records/q6-machine.jsonl")
        let data = try JSONSerialization.data(withJSONObject: line, options: [.sortedKeys])
        let text = (String(data: data, encoding: .utf8) ?? "") + "\n"
        if FileManager.default.fileExists(atPath: url.path) {
            let handle = try FileHandle(forWritingTo: url)
            defer { try? handle.close() }
            try handle.seekToEnd()
            try handle.write(contentsOf: Data(text.utf8))
        } else {
            try text.write(to: url, atomically: true, encoding: .utf8)
        }
        print("q6 machine \(side) #\(trial) pass=\(pass) exposed=\(exposed)")
        NSRunningApplication(processIdentifier: helperPID)?.terminate()
        exit(pass ? 0 : 2)
    }

    static func restore() throws {
        let url = spikeRoot().appendingPathComponent("records/restore-state.json")
        guard let data = try? Data(contentsOf: url),
              let object = try JSONSerialization.jsonObject(with: data) as? [String: Any],
              let pid = object["pid"] as? Int,
              let frames = object["frames"] as? [[String: Double]]
        else {
            print("no restore state")
            return
        }
        let windows = AX.windows(pid: pid_t(pid))
        for (window, frame) in zip(windows, frames) {
            _ = AX.setPosition(window, x: frame["x"] ?? 0, y: frame["y"] ?? 0)
        }
        print("restore attempted for pid \(pid)")
    }

    static func saveRestore(pid: pid_t, frames: [Frame]) throws {
        let payload: [String: Any] = [
            "pid": Int(pid),
            "frames": frames.map { ["x": $0.x, "y": $0.y, "w": $0.w, "h": $0.h] },
        ]
        let data = try JSONSerialization.data(withJSONObject: payload, options: [.sortedKeys])
        let dir = spikeRoot().appendingPathComponent("records")
        try FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
        try data.write(to: dir.appendingPathComponent("restore-state.json"))
    }

    static func pidForExternal(_ bundleID: String) throws -> pid_t {
        guard let app = NSRunningApplication.runningApplications(withBundleIdentifier: bundleID).first else {
            throw SpikeError.message("app not running")
        }
        return app.processIdentifier
    }
}

final class WindowObserver {
    enum Kind { case create, destroy }
    let pid: pid_t
    var created = false
    var destroyed = false
    private var observer: AXObserver?

    init(pid: pid_t) { self.pid = pid }

    func reset() {
        created = false
        destroyed = false
    }

    func start() throws {
        var createdObserver: AXObserver?
        let callback: AXObserverCallback = { _, _, notification, refcon in
            guard let refcon else { return }
            let observer = Unmanaged<WindowObserver>.fromOpaque(refcon).takeUnretainedValue()
            let name = notification as String
            if name == (kAXWindowCreatedNotification as String) { observer.created = true }
            if name == (kAXUIElementDestroyedNotification as String) { observer.destroyed = true }
        }
        let status = AXObserverCreate(pid, callback, &createdObserver)
        guard status == .success, let createdObserver else { throw SpikeError.message("observer failed") }
        observer = createdObserver
        let app = AXUIElementCreateApplication(pid)
        let refcon = Unmanaged.passUnretained(self).toOpaque()
        AXObserverAddNotification(createdObserver, app, kAXWindowCreatedNotification as CFString, refcon)
        AXObserverAddNotification(createdObserver, app, kAXUIElementDestroyedNotification as CFString, refcon)
        CFRunLoopAddSource(CFRunLoopGetCurrent(), AXObserverGetRunLoopSource(createdObserver), .defaultMode)
    }

    func wait(kind: Kind, timeout: TimeInterval) -> Bool {
        let deadline = Date().addingTimeInterval(timeout)
        while Date() < deadline {
            CFRunLoopRunInMode(.defaultMode, 0.1, true)
            if kind == .create && created { return true }
            if kind == .destroy && destroyed { return true }
        }
        return kind == .create ? created : destroyed
    }

    func stop() {
        if let observer {
            CFRunLoopRemoveSource(CFRunLoopGetCurrent(), AXObserverGetRunLoopSource(observer), .defaultMode)
        }
    }
}

// MARK: - Check

enum Checker {
    struct Verdict {
        var text: String
    }

    static func printConclusion(records: URL) throws {
        let verdict = try conclude(records: records)
        print(verdict)
    }

    static func conclude(records: URL) throws -> String {
        let rows = try load(records)
        let q1 = rows.filter { $0["kind"] as? String == "q1" }
        let q3 = rows.filter { $0["kind"] as? String == "q3" }
        let q6 = rows.filter { $0["kind"] as? String == "q6" }

        if q1.contains(where: { ($0["pass"] as? Bool) == false }) {
            return "不做產品"
        }
        let machine = q6.filter { ($0["phase"] as? String) == "machine" }
        if machine.contains(where: { ($0["pass"] as? Bool) == false }) {
            return "不做產品"
        }

        let q1Complete = q1.count >= 4 && q1.allSatisfy { ($0["pass"] as? Bool) == true }
        let spaces = q3.first { ($0["phase"] as? String) == "spaces" }
        let spacesDone = (spaces?["status"] as? String) == "pass" || (spaces?["status"] as? String) == "fail"
        let drag = q6.first { ($0["phase"] as? String) == "fi-drag" }
        let dragDone = (drag?["status"] as? String) == "pass" || (drag?["status"] as? String) == "fail"
        let machineComplete = machine.count >= 6 && machine.allSatisfy { ($0["pass"] as? Bool) == true }

        if !q1Complete || !spacesDone || !machineComplete || !dragDone {
            return "未確認，不得進產品"
        }
        if (spaces?["status"] as? String) == "fail" {
            return "離開該 Space 時暫停，或待 Fi 決定停止"
        }
        if (drag?["status"] as? String) == "fail" {
            return "不做產品"
        }
        return "可提請 Fi 決定是否做產品"
    }

    static func load(_ directory: URL) throws -> [[String: Any]] {
        guard let files = try? FileManager.default.contentsOfDirectory(at: directory, includingPropertiesForKeys: nil) else { return [] }
        var rows: [[String: Any]] = []
        for file in files where file.pathExtension == "jsonl" {
            let text = try String(contentsOf: file, encoding: .utf8)
            for line in text.split(separator: "\n") {
                if let data = line.data(using: .utf8),
                   let object = try JSONSerialization.jsonObject(with: data) as? [String: Any] {
                    rows.append(object)
                }
            }
        }
        return rows
    }
}

enum SelfTest {
    static func run() throws {
        let cases: [(String, [[String: Any]], String)] = [
            ("1 fail", q1(pass: false) + q3(status: "pass") + q6(machinePass: true, drag: "pass"), "不做產品"),
            ("6 fail", q1(pass: true) + q3(status: "pass") + q6(machinePass: false, drag: "pass"), "不做產品"),
            ("3 fail", q1(pass: true) + q3(status: "fail") + q6(machinePass: true, drag: "pass"), "離開該 Space 時暫停，或待 Fi 決定停止"),
            ("missing", q1(pass: true) + q6(machinePass: true, drag: "pass"), "未確認，不得進產品"),
            ("6 missing drag", q1(pass: true) + q3(status: "pass") + q6(machinePass: true, drag: nil), "未確認，不得進產品"),
            ("all pass", q1(pass: true) + q3(status: "pass") + q6(machinePass: true, drag: "pass"), "可提請 Fi 決定是否做產品"),
        ]
        for (name, rows, expected) in cases {
            let dir = FileManager.default.temporaryDirectory.appendingPathComponent("spike-self-\(UUID().uuidString)")
            try FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
            let file = dir.appendingPathComponent("case.jsonl")
            let lines = try rows.map { row -> String in
                let data = try JSONSerialization.data(withJSONObject: row, options: [.sortedKeys])
                return String(data: data, encoding: .utf8) ?? ""
            }
            try lines.joined(separator: "\n").write(to: file, atomically: true, encoding: .utf8)
            let got = try Checker.conclude(records: dir)
            if got != expected {
                throw SpikeError.message("self-test \(name): expected \(expected), got \(got)")
            }
            print("self-test \(name): \(got)")
        }
        print("self-test passed")
    }

    static func q1(pass: Bool) -> [[String: Any]] {
        ["test", "textedit"].flatMap { app in
            ["left", "right"].map { side in
                ["kind": "q1", "app": app, "side": side, "pass": pass]
            }
        }
    }

    static func q3(status: String) -> [[String: Any]] {
        [["kind": "q3", "phase": "spaces", "status": status]]
    }

    static func q6(machinePass: Bool, drag: String?) -> [[String: Any]] {
        var rows: [[String: Any]] = []
        for side in ["left", "right"] {
            for trial in 1...3 {
                rows.append(["kind": "q6", "phase": "machine", "side": side, "trial": trial, "pass": machinePass])
            }
        }
        if let drag {
            rows.append(["kind": "q6", "phase": "fi-drag", "status": drag])
        }
        return rows
    }
}
