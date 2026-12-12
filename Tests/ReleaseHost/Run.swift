import AppKit
import Foundation
import CryptoKit

struct HostError: LocalizedError {
    let message: String
    var errorDescription: String? { message }
}

@main struct HostRun {
    static func windowServerResidentMiB() -> Double? {
        guard let pid = ProcessInfo.processInfo.environment["SHOUBIAN_WINDOWSERVER_PID"], Int32(pid) != nil else { return nil }
        let process = Process(), pipe = Pipe()
        process.executableURL = URL(fileURLWithPath:"/bin/ps")
        process.arguments = ["-p",pid,"-o","rss="]
        process.standardOutput = pipe
        do { try process.run() } catch { return nil }
        let bytes = pipe.fileHandleForReading.readDataToEndOfFile()
        process.waitUntilExit()
        guard process.terminationStatus == 0, let kib = Double(String(decoding:bytes,as:UTF8.self).trimmingCharacters(in:.whitespacesAndNewlines)) else { return nil }
        return kib / 1024
    }
    static func diagnostic(_ message: String) {
        let text = ISO8601DateFormatter().string(from:Date()) + " " + message + "\n"
        FileHandle.standardError.write(Data(text.utf8))
    }
    @MainActor static func main() async {
        do { try await verify() }
        catch { diagnostic(error.localizedDescription); exit(1) }
    }
    @MainActor static func verify() async throws {
        guard CommandLine.arguments.count == 7 else { throw HostError(message:"需要 bundle、采样器、报告路径、预热秒数、采样秒数和轮次") }
        let bundle = URL(fileURLWithPath:CommandLine.arguments[1]).resolvingSymlinksInPath()
        let sampler = CommandLine.arguments[2], report = URL(fileURLWithPath:CommandLine.arguments[3])
        let warm = Int(CommandLine.arguments[4])!, duration = Int(CommandLine.arguments[5])!, count = Int(CommandLine.arguments[6])!
        guard let staged = Bundle(url:bundle), staged.bundleIdentifier == "com.tiwei.puar",
              let executable = staged.executableURL else { throw HostError(message:"测试副本标识错误") }
        let id = "com.tiwei.puar"
        let digest = try SHA256.hash(data:Data(contentsOf:executable)).map { String(format:"%02x",$0) }.joined()
        let env = ProcessInfo.processInfo.environment
        if let expected = env["SHOUBIAN_EXPECTED_RELEASE_SHA256"], expected != digest {
            throw HostError(message:"测试副本 SHA256 与要求版本不同")
        }
        guard NSRunningApplication.runningApplications(withBundleIdentifier:id).isEmpty else { throw HostError(message:"请先从菜单退出已运行的 Puar，再测冷启动。") }
        var runs = [[String:Any]]()
        for trial in 1...count {
            guard NSRunningApplication.runningApplications(withBundleIdentifier:id).isEmpty else {
                throw HostError(message:"第 \(trial) 轮已有同标识实例，停止冷启动")
            }
            let windowServerBefore = windowServerResidentMiB()
            let config = NSWorkspace.OpenConfiguration()
            config.activates = env["SHOUBIAN_CHECK_WINDOW"] == "1"; config.createsNewApplicationInstance = true
            // Keep the launch's Application Support files away from the user's saved work.
            let home = bundle.deletingLastPathComponent().deletingLastPathComponent().appendingPathComponent("fixture-home")
            try FileManager.default.createDirectory(at:home,withIntermediateDirectories:true)
            config.environment = ["CFFIXED_USER_HOME":home.path]
            config.arguments = ["-clipboard.history","NO","-relay.automatic","NO","-relay.resumeOnLaunch","NO"]
            let began = Date()
            let started = try await NSWorkspace.shared.openApplication(at:bundle,configuration:config)
            guard started.bundleURL?.resolvingSymlinksInPath() == bundle else { throw HostError(message:"实际应用路径不符") }
            defer { if !started.isTerminated { _ = started.terminate() } }
            let pid = started.processIdentifier
            diagnostic("第 \(trial) 轮启动 PID \(pid)，SHA256 \(digest)，预热 \(warm) 秒，采样 \(duration) 秒")
            func check(_ phase: String) throws {
                let elapsed = Int(Date().timeIntervalSince(began))
                guard !started.isTerminated, kill(pid,0) == 0 else {
                    throw HostError(message:"第 \(trial) 轮 PID \(pid) 在\(phase)第 \(elapsed) 秒结束，未计为通过；可用系统日志核查该 PID 的终止原因")
                }
            }
            let warmUntil = ProcessInfo.processInfo.systemUptime + Double(max(2,warm))
            while ProcessInfo.processInfo.systemUptime < warmUntil {
                try check("预热")
                try await Task.sleep(for:.seconds(min(2,max(0,warmUntil - ProcessInfo.processInfo.systemUptime))))
            }
            try check("预热结束")
            // 菜单栏初始化异常时进程仍然存活。前台冒烟测试必须看到本次启动的普通窗口。
            if config.activates {
                func hasWindow() -> Bool {
                    let windows = CGWindowListCopyWindowInfo(.optionOnScreenOnly, kCGNullWindowID) as? [[String: Any]]
                    return windows?.contains { info in
                        guard info["kCGWindowOwnerPID"] as? Int32 == pid,
                              info["kCGWindowLayer"] as? Int == 0,
                              let bounds = info["kCGWindowBounds"] as? [String: CGFloat] else { return false }
                        return (bounds["Width"] ?? 0) >= 300 && (bounds["Height"] ?? 0) >= 200
                    } == true
                }
                for _ in 0..<80 {
                    if hasWindow() { break }
                    try check("等待窗口")
                    try await Task.sleep(for: .milliseconds(100))
                }
                guard hasWindow() else { throw HostError(message: "进程存在，但未显示主窗口或权限引导窗口") }
                diagnostic("已确认可见窗口")
            }
            diagnostic("第 \(trial) 轮 PID \(pid) 预热完成，开始正式采样")
            var services: Process?
            if trial == 1, let script = env["SHOUBIAN_IDLE_SERVICES"], let out = env["SHOUBIAN_IDLE_SERVICES_REPORT"] {
                let probe = Process()
                probe.executableURL = URL(fileURLWithPath:"/usr/bin/python3")
                probe.arguments = ["-I",script,bundle.path,out,String(pid)]
                try probe.run(); services = probe
            }
            defer { if let services, services.isRunning { services.terminate() } }
            var footprints = [Double](), times = [UInt64](), uptimes = [Double]()
            var countersAtStart: [UInt64]?, countersAtEnd = [UInt64]()
            let clock = ProcessInfo.processInfo.systemUptime
            while true {
                try check("采样期间")
                let p = Process(), pipe = Pipe()
                p.executableURL = URL(fileURLWithPath:sampler)
                p.arguments = [String(started.processIdentifier)]
                p.standardOutput = pipe
                try p.run()
                let raw = pipe.fileHandleForReading.readDataToEndOfFile()
                p.waitUntilExit()
                let parts = String(decoding:raw,as:UTF8.self).split(whereSeparator: { $0.isWhitespace }).compactMap { UInt64($0) }
                guard p.terminationStatus == 0, parts.count == 5 else { throw HostError(message:"无法读取 Puar 进程占用") }
                if countersAtStart == nil { countersAtStart = parts }
                countersAtEnd = parts
                uptimes.append(ProcessInfo.processInfo.systemUptime)
                footprints.append(Double(parts[0]) / 1048576); times.append(parts[1])
                let remaining = Double(duration) - (ProcessInfo.processInfo.systemUptime - clock)
                if remaining <= 0 { break }
                try await Task.sleep(for:.seconds(min(5,remaining)))
            }
            if let services {
                guard !services.isRunning, services.terminationStatus == 0 else {
                    throw HostError(message:"与 PID \(pid) 同步的 12 次服务采样失败")
                }
            }
            let sorted = footprints.sorted()
            let elapsed = uptimes.last! - uptimes.first!
            let cpu = Double(times.last! - times.first!) / 1e9 / max(0.001,elapsed) * 100
            var result: [String:Any] = ["trial":trial,"seconds":elapsed,"warmupSeconds":max(2,warm),"samples":sorted.count,
                "footprintMedianMiB":sorted[sorted.count/2],"footprintP95MiB":sorted[max(0,Int(ceil(Double(sorted.count)*0.95))-1)],
                "meanCPUPercent":cpu,"registeredBundle":id,"pid":pid,"executableSHA256":digest,"startedAt":ISO8601DateFormatter().string(from:began),"LSUIElement": started.activationPolicy == .accessory]
            if let first = countersAtStart {
                result["diskWrittenBytes"] = countersAtEnd[2] - first[2]
                result["packageIdleWakeups"] = countersAtEnd[3] - first[3]
                result["interruptWakeups"] = countersAtEnd[4] - first[4]
            }
            if let before = windowServerBefore, let after = windowServerResidentMiB() {
                result["windowServerRSSBeforeLaunchMiB"] = before
                result["windowServerRSSAfterSamplingMiB"] = after
            }
            print("第 \(trial) 轮，\(sorted.count) 次采样，P95 \(sorted[max(0,Int(ceil(Double(sorted.count)*0.95))-1)]) MiB")
            guard started.terminate() else { throw HostError(message:"未能向本次启动的 Puar 发出正常退出请求") }
            for _ in 0..<60 where !started.isTerminated { try await Task.sleep(for:.milliseconds(100)) }
            guard started.isTerminated else { throw HostError(message:"Puar 仍在收尾或等待保存") }
            result["normalTerminationRequestedAndObserved"] = true
            runs.append(result)
            try JSONSerialization.data(withJSONObject:runs,options:[.prettyPrinted,.sortedKeys]).write(to:report,options:.atomic)
            diagnostic("第 \(trial) 轮 PID \(pid) 已按要求正常退出，完成 \(sorted.count) 次采样")
        }
    }
}
