import AppKit

@main
enum Entry {
    @MainActor static func main() {
        RelayHelperDaemon.defaultFanControlHandler = { manual, targets in
            try AppleSMC.applyFanTargetsAsRoot(manual: manual, targetRPMByIndex: targets)
        }
        let firstArg = CommandLine.arguments.dropFirst().first
        if firstArg == "--helper-daemon" { exit(RelayHelperDaemon.runAsSystemDaemon()) }
        if firstArg == "--watch-core" { exit(CoreWatch.run()) }
        AppLog.installCrashHandlers()
        if Array(CommandLine.arguments.dropFirst()) == ["--import-clipy-snippets"] {
            do {
                let source = try ClipySnippets.read()
                let result = try ClipRepository(url: ClipRepository.defaultURL).importSnippets(source)
                print(result.message)
                return
            } catch { fputs("导入失败，\(error.localizedDescription)\n", stderr); exit(1) }
        }
        let app = NSApplication.shared
        if CommandLine.arguments.count == 3, CommandLine.arguments[1] == "--report-permissions" {
            do { try PermissionReport.write(to:URL(fileURLWithPath:CommandLine.arguments[2])); return }
            catch { fputs("无法创建权限报告。\n",stderr); exit(1) }
        }
        app.setActivationPolicy(.regular)
        LegacyPreferencesMigration.migrateIfNeeded()
        let delegate = AppDelegate()
        app.delegate = delegate
        withExtendedLifetime(delegate) { app.run() }
    }
}
