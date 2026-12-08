import AppKit
import SwiftUI
import UniformTypeIdentifiers

struct PreferenceCard<Content: View>: View {
    var title: String?
    @ViewBuilder var content: () -> Content

    init(_ title: String? = nil, @ViewBuilder content: @escaping () -> Content) {
        self.title = title
        self.content = content
    }

    var body: some View {
        VStack(alignment: .leading, spacing: 7) {
            if let title {
                Text(title)
                    .font(.system(size: 12, weight: .semibold))
                    .foregroundStyle(HandworkStyle.textSecondary)
                    .accessibilityAddTraits(.isHeader)
                    .padding(.leading, 4)
            }
            HandworkCard(padding: 0) {
                VStack(alignment: .leading, spacing: 0, content: content)
                    .frame(maxWidth: .infinity, alignment: .leading)
            }
        }
    }
}

struct PreferenceRule: View {
    var body: some View {
        HandworkDivider().padding(.horizontal, 16)
    }
}

struct PreferenceRow<Control: View>: View {
    let title: String
    var detail: String?
    var icon: String?
    @ViewBuilder var control: () -> Control

    init(_ title: String, detail: String? = nil, @ViewBuilder control: @escaping () -> Control) {
        self.init(title, detail: detail, icon: nil, control: control)
    }

    init(_ title: String, detail: String? = nil, icon: String? = nil, @ViewBuilder control: @escaping () -> Control) {
        self.title = title
        self.detail = detail
        self.icon = icon
        self.control = control
    }

    var body: some View {
        HStack(spacing: 10) {
            if let icon {
                Image(systemName: icon)
                    .font(.system(size: 13, weight: .medium))
                    .foregroundStyle(HandworkStyle.inkAccent)
                    .frame(width: 27, height: 27)
                    .background(HandworkStyle.softAccent, in: HandworkStyle.shape(HandworkStyle.Radius.button))
                    .accessibilityHidden(true)
            }
            VStack(alignment: .leading, spacing: 4) {
                Text(title).font(HandworkStyle.rowTitle).monospacedDigit()
                    .foregroundStyle(HandworkStyle.textPrimary)
                if let detail {
                    Text(detail).font(HandworkStyle.caption).foregroundStyle(HandworkStyle.textSecondary)
                        .fixedSize(horizontal: false, vertical: true)
                }
            }
            Spacer(minLength: 0)
            control()
        }
        .padding(.horizontal, 16)
        .padding(.vertical, 9)
        .frame(minHeight: 46)
    }
}

struct PreferenceSwitch: View {
    let title: String
    var detail: String?
    var icon: String? = nil
    @Binding var enabled: Bool

    var body: some View {
        PreferenceRow(title, detail: detail, icon: icon) {
            Toggle(title, isOn: $enabled)
                .labelsHidden()
                .toggleStyle(HandworkSwitchToggleStyle())
                .accessibilityLabel(title)
        }
    }
}

struct LocalStorageOverview: View {
    @State private var summary: LocalStorageSummary?
    @State private var refreshID = 0
    @State private var isRefreshing = true
    @State private var folderOpenFailed = false

    var body: some View {
        VStack(alignment: .leading, spacing: 0) {
            usageRow("待办与笔记库", icon: "note.text", usage: summary?.organizer)
            PreferenceRule()
            usageRow("剪贴板历史库", icon: "list.clipboard", usage: summary?.clipboard)
            PreferenceRule()
            usageRow("屏幕贴图库", icon: "photo.on.rectangle", usage: summary?.pins)
                .help(LocalStorageSummary.pinsDirectory.path)
            PreferenceRule()
            VStack(alignment: .leading, spacing: 9) {
                HStack(spacing: 8) {
                    Button { Task { await openDirectory() } } label: {
                        Label("在访达中打开数据目录", systemImage: "folder")
                    }
                    Spacer(minLength: 0)
                    Button { refreshID += 1 } label: {
                        Label {
                            Text("刷新")
                        } icon: {
                            if isRefreshing { ProgressView().controlSize(.mini) }
                            else { Image(systemName: "arrow.clockwise") }
                        }
                    }
                    .disabled(isRefreshing)
                    .accessibilityValue(isRefreshing ? "正在统计" : "")
                }
                .buttonStyle(HandworkSecondaryButtonStyle()).controlSize(.small)
                Text("所有笔记、待办、剪贴板与贴图均仅存于本机，不会上传云端。")
                    .font(HandworkStyle.caption).foregroundStyle(HandworkStyle.textSecondary)
                    .fixedSize(horizontal: false, vertical: true)
                if folderOpenFailed {
                    HandworkStatusBanner(tone: .warning, message: "无法打开数据目录，请检查访问权限后重试。")
                }
            }
            .padding(.horizontal, 16).padding(.vertical, 12)
        }
        .task(id: refreshID) {
            isRefreshing = true
            let scan = Task.detached(priority: .utility) { LocalStorageSummary.read() }
            let result = await withTaskCancellationHandler {
                await scan.value
            } onCancel: { scan.cancel() }
            guard !Task.isCancelled else { return }
            summary = result
            isRefreshing = false
        }
    }

    private func usageRow(_ title: String, icon: String, usage: LocalStorageSummary.Usage?) -> some View {
        PreferenceRow(title, icon: icon) {
            Text(verbatim: usage?.label ?? "正在统计…")
                .font(HandworkStyle.bodyFont).monospacedDigit().foregroundStyle(HandworkStyle.textSecondary)
        }
        .accessibilityElement(children: .combine)
    }

    private func openDirectory() async {
        do {
            let directory = try await Task.detached(priority: .userInitiated) {
                let url = LocalStorageSummary.dataDirectory
                try FileManager.default.createDirectory(at: url, withIntermediateDirectories: true,
                                                        attributes: [.posixPermissions: 0o700])
                return url
            }.value
            _ = try await NSWorkspace.shared.open(directory, configuration: NSWorkspace.OpenConfiguration())
            folderOpenFailed = false
        } catch {
            folderOpenFailed = true
        }
    }
}

struct LocalStorageSummary: Sendable {
    enum Usage: Equatable, Sendable {
        case missing, unreadable, measured(bytes: Int64, images: Int? = nil)

        var label: String {
            switch self {
            case .missing: return "尚未建立"
            case .unreadable: return "无法读取"
            case let .measured(bytes, images):
                let size = bytes < 1_000 ? "\(bytes) 字节" : ByteCountFormatter.string(fromByteCount: bytes, countStyle: .file)
                return images.map { "\(size) · \($0) 张" } ?? size
            }
        }
    }

    static let dataDirectory = URL.applicationSupportDirectory.appending(path: "Shoubian", directoryHint: .isDirectory)
    static let pinsDirectory: URL = {
        // 已有贴图库继续在原处读写，避免把升级前后的贴图分散到两个目录。
        for name in ["手作贴图", "轻拾贴图"] {
            let existing = URL.picturesDirectory.appending(path: name, directoryHint: .isDirectory)
            if FileManager.default.fileExists(atPath: existing.path) { return existing }
        }
        return URL.picturesDirectory.appending(path: "Puar 贴图", directoryHint: .isDirectory)
    }()
    let organizer: Usage
    let clipboard: Usage
    let pins: Usage

    static func read(dataDirectory: URL = Self.dataDirectory, pinsDirectory: URL = Self.pinsDirectory) -> Self {
        Self(organizer: databaseUsage(in: dataDirectory, named: "organizer.sqlite"),
             clipboard: databaseUsage(in: dataDirectory, named: "clipboard.sqlite"),
             pins: pinUsage(in: pinsDirectory))
    }

    private static func databaseUsage(in directory: URL, named name: String) -> Usage {
        var bytes: Int64?
        do {
            for suffix in ["", "-wal", "-shm", "-journal"] {
                let url = directory.appendingPathComponent(name + suffix)
                guard let values = try metadata(at: url, keys: [.isRegularFileKey, .fileSizeKey]) else { continue }
                guard values.isRegularFile == true, let size = values.fileSize else { return .unreadable }
                bytes = (bytes ?? 0) + Int64(size)
            }
        } catch { return .unreadable }
        return bytes.map { .measured(bytes: $0) } ?? .missing
    }

    private static func pinUsage(in directory: URL) -> Usage {
        do {
            guard let root = try metadata(at: directory, keys: [.isDirectoryKey]) else { return .missing }
            let keys: Set<URLResourceKey> = [.isRegularFileKey, .fileSizeKey, .contentTypeKey]
            var complete = true
            guard root.isDirectory == true,
                  let entries = FileManager.default.enumerator(at: directory, includingPropertiesForKeys: Array(keys),
                      errorHandler: { _, _ in complete = false; return false }) else { return .unreadable }
            var bytes: Int64 = 0
            var images = 0
            for case let file as URL in entries {
                try Task.checkCancellation()
                guard let values = try metadata(at: file, keys: keys), values.isRegularFile == true else { continue }
                guard let size = values.fileSize else { return .unreadable }
                bytes += Int64(size)
                if values.contentType?.conforms(to: .image) == true { images += 1 }
            }
            return complete ? .measured(bytes: bytes, images: images) : .unreadable
        } catch { return .unreadable }
    }

    private static func metadata(at url: URL, keys: Set<URLResourceKey>) throws -> URLResourceValues? {
        do { return try url.resourceValues(forKeys: keys) }
        catch let error as CocoaError where error.code == .fileReadNoSuchFile || error.code == .fileNoSuchFile { return nil }
    }
}

struct PreferenceInputStyle<Trailing: View>: ViewModifier {
    let trailing: Trailing
    @FocusState private var focused: Bool
    @Environment(\.displayScale) private var scale

    init(@ViewBuilder trailing: () -> Trailing) {
        self.trailing = trailing()
    }

    init() where Trailing == EmptyView {
        self.init { EmptyView() }
    }

    func body(content: Content) -> some View {
        let shape = HandworkStyle.shape(HandworkStyle.Radius.button)
        HStack(spacing: 6) {
            content.textFieldStyle(.plain).focused($focused)
                .font(HandworkStyle.bodyFont)
                .foregroundStyle(HandworkStyle.textPrimary)
                .frame(maxWidth: .infinity, alignment: .leading)
            trailing
        }
        .padding(.horizontal, 9).padding(.vertical, 5)
        .frame(minHeight: 30)
        .background(HandworkStyle.surfaceElevated, in: shape)
        .overlay {
            shape.strokeBorder(focused ? HandworkStyle.accent : HandworkStyle.strokeStrong,
                               lineWidth: focused ? 1.5 : HandworkStyle.hairline(scale))
                .allowsHitTesting(false)
        }
    }
}
