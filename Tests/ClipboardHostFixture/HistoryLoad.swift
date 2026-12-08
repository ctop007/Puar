import AppKit
import Darwin

extension FixtureRunner {
    /// Dedicated background process. Timer observation ends before CPU and disk sampling starts.
    func measureHistoryLoad(repository: ClipRepository) async throws {
        let now = Date()
        for index in 0..<200 {
            let group = index.isMultiple(of: 10) ? "测试分组" : "一般文本"
            let text = "\(group) 第\(index)条\n" + String(repeating: "合成内容，仅用于本机基准。", count: 24)
            try repository.record(text, source: "测试来源", now: now.addingTimeInterval(Double(index)), days: 7, limit: 200)
        }
        controller.setPreference(true, key: ClipPref.history)
        let deadline = Date().addingTimeInterval(4)
        while controller.history.count != 200, Date() < deadline { try await Task.sleep(nanoseconds: 10_000_000) }
        guard controller.history.count == 200 else { throw ProofError.failed("容量样本未就绪") }

        var lastTimer: Timer?
        var scheduled: [Double] = []
        let pollEnd = Date().addingTimeInterval(22)
        while Date() < pollEnd {
            if let timer = Mirror(reflecting: controller!).descendant("timer") as? Timer, timer !== lastTimer {
                lastTimer = timer
                scheduled.append(timer.fireDate.timeIntervalSinceNow)
            }
            try await Task.sleep(nanoseconds: 40_000_000)
        }
        let short = scheduled.filter { (0.32...0.50).contains($0) }
        let long = scheduled.filter { (1.06...1.23).contains($0) }
        guard short.count >= 12, long.count >= 3 else { throw ProofError.failed("未观察到初始及退避定时器，实测 \(scheduled)") }
        let idleStart = ProcessInfo.processInfo.systemUptime
        let before = try usage()
        try await Task.sleep(nanoseconds: 30_000_000_000)
        let after = try usage()
        let duration = ProcessInfo.processInfo.systemUptime - idleStart
        let cpuMs = (after.cpuSeconds - before.cpuSeconds) * 1_000
        var queryMs: [Double] = []
        var checksum = 0
        for _ in 0..<100 {
            let start = ProcessInfo.processInfo.systemUptime
            checksum += controller.rows(snippets: false, query: "测试分组").count
            queryMs.append((ProcessInfo.processInfo.systemUptime - start) * 1_000)
        }
        guard checksum == 2_000 else { throw ProofError.failed("实际查询结果数量有误") }
        let sorted = queryMs.sorted()
        results["scope"] = "background native fixture, unique named pasteboard, temporary SQLite, no windows"
        results["retainedRows"] = controller.history.count
        results["timerObservationSeconds"] = 22
        results["scheduledTimerSeconds"] = scheduled
        results["shortTimersObserved"] = short.count
        results["backedOffTimersObserved"] = long.count
        results["unobservedIdleDurationSeconds"] = duration
        results["processCPUms"] = cpuMs
        results["processMeanCPUPercentOfOneCore"] = cpuMs / (duration * 10)
        results["processDiskWrittenBytes"] = after.diskWrites - before.diskWrites
        results["filter"] = ["scope": "production in-memory rows query, 200 rows, 20 matches, no rendering",
                             "samples": 100, "p50Ms": sorted[49], "p95Ms": sorted[94]] as [String: Any]
    }

    private func usage() throws -> (cpuSeconds: Double, diskWrites: UInt64) {
        var value = rusage_info_v4()
        var cpu = rusage()
        let status = withUnsafeMutablePointer(to: &value) {
            $0.withMemoryRebound(to: rusage_info_t?.self, capacity: 1) {
                proc_pid_rusage(getpid(), RUSAGE_INFO_V4, $0)
            }
        }
        guard status == 0, getrusage(RUSAGE_SELF, &cpu) == 0 else { throw ProofError.failed("读取夹具进程 CPU 与磁盘计数失败") }
        let seconds = Double(cpu.ru_utime.tv_sec + cpu.ru_stime.tv_sec)
        let fractional = Double(cpu.ru_utime.tv_usec + cpu.ru_stime.tv_usec) / 1_000_000
        return (seconds + fractional, value.ri_diskio_byteswritten)
    }
}
