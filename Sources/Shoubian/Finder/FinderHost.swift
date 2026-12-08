import AppKit
import FinderMenuKit

@MainActor
enum FinderHost {
    static func perform(_ id: UUID, onSendToPhone: (([URL]) -> Void)? = nil) async {
        do {
            let store = try FinderStore.shared()
            let request: FinderRequest
            do { request = try store.take(id) }
            catch let error as CocoaError where error.code == .fileNoSuchFile || error.code == .fileReadNoSuchFile { return }
            switch request.command {
            case .create(let template):
                guard let directory = request.selection.creationDirectory else { throw FinderIntegrationError.invalidDestination }
                let file = try await Task.detached(priority: .userInitiated) { try template.create(in: directory) }.value
                NSWorkspace.shared.activateFileViewerSelecting([file])
            case .openApplication(let appID):
                guard let app = try store.preferences().applications.first(where: { $0.id == appID })?.url else {
                    throw FinderIntegrationError.applicationMissing
                }
                try await open(request.selection.urls, with: app)
            case .chooseApplication:
                NSApp.activate(ignoringOtherApps: true)
                guard let app = FinderAppPicker.choose(multiple: false).first else { return }
                try await open(request.selection.urls, with: app)
            case .sendToPhone:
                onSendToPhone?(request.selection.urls)
            }
        } catch {
            NSApp.activate(ignoringOtherApps: true)
            let alert = NSAlert()
            alert.messageText = "右键操作未完成"
            alert.informativeText = error.localizedDescription
            alert.runModal()
        }
    }

    private static func open(_ urls: [URL], with app: URL) async throws {
        _ = try await NSWorkspace.shared.open(urls, withApplicationAt: app, configuration: .init())
    }
}
