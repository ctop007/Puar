import AppKit
import Carbon
import NaturalLanguage
import SwiftUI

@MainActor
final class TranslationModel: ObservableObject {
    enum Phase: Equatable {
        case idle, recognizing, working, ready, failed(String)
        var message: String {
            switch self {
            case .idle, .ready: return ""
            case .recognizing: return "正在识别文字…"
            case .working: return "正在翻译…"
            case .failed(let message): return message
            }
        }
    }

    struct ServiceResult: Identifiable {
        let id: UUID
        let name: String
        var blocks: [OCRBlock] = []
        var error: String?
        var text: String { blocks.map(\.text).joined(separator: "\n") }
    }
    @Published private(set) var results = [ServiceResult]()
    @Published private(set) var phase: Phase = .idle
    @Published private(set) var output: [OCRBlock] = []
    var translatedText: String { output.map(\.text).joined(separator: "\n") }
    private var task: Task<Void, Never>?
    private var deadline: Task<Void, Never>?
    private let client: DeepSeekClient.Factory?
    private let configuration: @MainActor () -> AIConfiguration
    private let makeService: (AIProvider) throws -> AIServiceClient
    private let recognitionTimeout: Duration
    private let translationTimeout: Duration

    // 系统首次准备多语言识别模型可能超过 30 秒，用户仍可随时关闭选区。
    init(recognitionTimeout: Duration = .seconds(75), translationTimeout: Duration = .seconds(120),
         configuration: @escaping @MainActor () -> AIConfiguration = { AIServiceStore.shared.configuration },
         makeService: @escaping (AIProvider) throws -> AIServiceClient = { try AIServiceClient(provider: $0) },
         client: DeepSeekClient.Factory? = nil) {
        self.configuration = configuration
        self.makeService = makeService
        self.recognitionTimeout = recognitionTimeout
        self.translationTimeout = translationTimeout
        self.client = client
    }

    func stop() {
        deadline?.cancel(); deadline = nil
        task?.cancel(); task = nil
        phase = .idle; output = []; results = []
    }

    /// 只取消尚未返回的服务，已经可用的译文仍可复制或回填。
    func cancelPending(message: String = "已取消") {
        guard phase == .working || phase == .recognizing else { return }
        guard !output.isEmpty else { stop(); return }
        deadline?.cancel(); deadline = nil
        task?.cancel(); task = nil
        for index in results.indices where results[index].blocks.isEmpty && results[index].error == nil {
            results[index].error = message
        }
        phase = .ready
    }

    private func start(_ stage: Phase, timeout: Duration, timeoutMessage: String,
                       finishPartial: (() -> Void)? = nil, operation: @escaping @MainActor () async throws -> Void) {
        stop()
        phase = stage
        deadline = Task {
            do { try await Task.sleep(for: timeout) } catch { return }
            if !output.isEmpty {
                cancelPending(message: timeoutMessage)
                finishPartial?()
            } else {
                stop()
                phase = .failed(timeoutMessage)
            }
        }
        task = Task {
            defer {
                if !Task.isCancelled {
                    deadline?.cancel(); deadline = nil
                    task = nil
                }
            }
            do {
                try Task.checkCancellation()
                try await operation()
            } catch {
                guard !Task.isCancelled else { return }
                if stage == .recognizing { phase = .failed("识别失败，请重新框选。") }
                else if let error = error as? TranslationError { phase = .failed(error.localizedDescription) }
                else if (error as? URLError)?.code == .timedOut { phase = .failed(timeoutMessage) }
                else { phase = .failed(error.localizedDescription) }
            }
        }
    }

    func recognize(_ image: CGImage, using recognizeText: @escaping (CGImage) async throws -> [OCRBlock] = CaptureOCR.recognize,
                   completion: @escaping ([OCRBlock], CaptureLanguage) -> Void) {
        start(.recognizing, timeout: recognitionTimeout, timeoutMessage: "文字识别超时，请缩小选区后重试。") { [self] in
            let blocks = try await recognizeText(image)
            try Task.checkCancellation()
            guard !blocks.isEmpty else { phase = .failed("没有识别到文字"); return }
            phase = .idle
            completion(blocks, CaptureLanguage.detect(blocks.map(\.text).joined(separator: "\n")))
        }
    }

    fileprivate func showResult(_ result: [OCRBlock]) {
        output = result
        phase = .ready
    }

    func run(_ input: [OCRBlock], source: CaptureLanguage, target: CaptureLanguage,
             preferredProviderID: UUID? = nil, completion: (() -> Void)? = nil) {
        guard !input.isEmpty else { stop(); return }
        if source == target {
            stop()
            showResult(input)
            completion?()
            return
        }
        let config = client == nil ? configuration() : nil
        let manualProvider = preferredProviderID.flatMap { id in config?.providers.first(where: { $0.id == id }) }
        let queue = manualProvider.map { [$0] } ?? (config?.translationQueue ?? [])
        let compareMode = manualProvider == nil && config?.translationRouting == .compare && queue.count > 1
        let attempts = manualProvider == nil && config?.translationRouting == .fallback ? max(1, queue.count) : 1
        start(.working, timeout: translationTimeout * attempts, timeoutMessage: "翻译服务响应超时，请重试。", finishPartial: completion) { [self] in
            if let client {
                let service = try await client()
                let blocks = try await service.translate(input, source: source, target: target) { [weak self] partial in
                    guard let self, self.phase == .working else { return }
                    self.output = partial
                }
                try Task.checkCancellation()
                showResult(blocks)
            } else {
                let makeService = self.makeService
                guard !queue.isEmpty else { throw TranslationError.routeFailure("请先在翻译设置中勾选 AI 服务，或在下方选择翻译模型。") }
                if compareMode {
                    results = queue.map { ServiceResult(id: $0.id, name: $0.name) }
                    await withTaskGroup(of: ServiceResult.self) { group in
                        for provider in queue {
                            group.addTask {
                                do {
                                    let blocks = try await Self.translate(input, with: provider, source: source, target: target, makeService: makeService)
                                    return ServiceResult(id: provider.id, name: provider.name, blocks: blocks)
                                } catch {
                                    return ServiceResult(id: provider.id, name: provider.name, error: error.localizedDescription)
                                }
                            }
                        }
                        for await reply in group {
                            guard !Task.isCancelled, let index = results.firstIndex(where: { $0.id == reply.id }) else { continue }
                            results[index] = reply
                            output = results.first(where: { !$0.blocks.isEmpty })?.blocks ?? []
                        }
                    }
                    try Task.checkCancellation()
                    guard !output.isEmpty else { throw TranslationError.routeFailure("所选服务均未能完成翻译。") }
                    phase = .ready
                } else {
                    let winner = try await AIServiceRouter.firstAvailable(in: queue) { provider in
                        try await Self.translate(input, with: provider, source: source, target: target, makeService: makeService) { [weak self] partial in
                            guard let self, self.phase == .working else { return }
                            self.output = partial
                        }
                    }
                    try Task.checkCancellation()
                    results = [ServiceResult(id: winner.provider.id, name: winner.provider.name, blocks: winner.value)]
                    showResult(winner.value)
                }
            }
            completion?()
        }
    }

    nonisolated private static func translate(_ input: [OCRBlock], with provider: AIProvider,
                                              source: CaptureLanguage, target: CaptureLanguage,
                                              makeService: (AIProvider) throws -> AIServiceClient,
                                              onPartial: (@MainActor ([OCRBlock]) -> Void)? = nil) async throws -> [OCRBlock] {
        let client = try makeService(provider)
        return try await DeepSeekClient(service: client).translate(input, source: source, target: target, onPartial: onPartial)
    }

}

@MainActor
final class DesktopTranslation: ObservableObject {
    let image: CGImage
    let translation: TranslationModel
    @Published private(set) var original = [OCRBlock]()
    @Published private(set) var detected = CaptureLanguage.automatic
    @Published var source = CaptureLanguage.automatic {
        didSet { if source != oldValue { translateRecognizedText() } }
    }
    @Published var target = CaptureLanguage.automatic {
        didSet { if target != oldValue { translateRecognizedText() } }
    }
    @Published var selectedService: UUID?
    @Published var showsOriginal = false
    @Published private(set) var copyNotice = ""
    private var noticeExpiry: Task<Void, Never>?

    init(image: CGImage, client: DeepSeekClient.Factory? = nil) {
        self.image = image
        translation = TranslationModel(client: client)
    }

    var sourceLanguage: CaptureLanguage { source == .automatic ? detected : source }
    var targetLanguage: CaptureLanguage { target == .automatic ? TextTranslator.preferredTarget(for: sourceLanguage) : target }
    var translatedBlocks: [OCRBlock] {
        if let result = translation.results.first(where: { $0.id == selectedService }), !result.blocks.isEmpty {
            return result.blocks
        }
        return translation.output
    }
    /// 识别已完成但译文尚未返回时，先在浮层展示已识别的原文，提供清晰的阶段反馈。
    var isPreviewingRecognizedText: Bool {
        !showsOriginal && translatedBlocks.isEmpty && !original.isEmpty
    }
    /// 已识别文字的有效字符数（不含空白与换行），用于阶段状态提示。
    var recognizedCharacterCount: Int {
        original.reduce(0) { count, block in
            count + block.text.filter { !$0.isWhitespace && !$0.isNewline }.count
        }
    }
    var visibleBlocks: [OCRBlock] {
        if showsOriginal { return original }
        let translated = translatedBlocks
        return translated.isEmpty ? original : translated
    }

    func retry() {
        if !original.isEmpty { translateRecognizedText(); return }
        showsOriginal = false
        translation.recognize(image) { [weak self] blocks, language in
            guard let self else { return }
            original = blocks
            detected = language
            translateRecognizedText()
        }
    }

    private func translateRecognizedText() {
        guard !original.isEmpty else { return }
        showsOriginal = false
        translation.run(original, source: sourceLanguage, target: targetLanguage)
    }

    func copy(_ text: String, to board: NSPasteboard) {
        guard !text.isEmpty else { return }
        board.clearContents()
        copyNotice = board.setString(text, forType: .string) ? "已复制" : "复制失败"
        noticeExpiry?.cancel()
        noticeExpiry = Task { [weak self] in
            do { try await Task.sleep(for: .seconds(1)) } catch { return }
            self?.copyNotice = ""
        }
    }

    func cancel() {
        noticeExpiry?.cancel()
        translation.stop()
    }
}

struct TranslationHistoryItem: Identifiable, Equatable {
    let id: UUID
    let source, target: CaptureLanguage
    let input, output: String
    let date: Date
}

@MainActor
final class TextTranslator: ObservableObject {
    static let limit = 10_000
    static let selectedProviderKey = "translation.panel.selectedProviderID"
    private let defaults: UserDefaults
    private var detectedLanguage: CaptureLanguage
    @Published var input: String {
        didSet {
            guard input != oldValue else { return }
            detectedLanguage = CaptureLanguage.detect(String(input.prefix(512)))
            recognizedBlocks = nil
            model.stop()
            notice = ""
        }
    }
    @Published var source: CaptureLanguage { didSet { if source != oldValue { model.stop(); notice = "" } } }
    @Published var target: CaptureLanguage { didSet { if target != oldValue { model.stop(); notice = "" } } }
    @Published var selectedProviderID: UUID? {
        didSet {
            guard selectedProviderID != oldValue else { return }
            if let selectedProviderID {
                defaults.set(selectedProviderID.uuidString, forKey: Self.selectedProviderKey)
            } else {
                defaults.removeObject(forKey: Self.selectedProviderKey)
            }
        }
    }
    @Published var notice: String
    @Published private(set) var history: [TranslationHistoryItem] = []
    let model: TranslationModel
    init(text: String, notice: String, client: DeepSeekClient.Factory? = nil, defaults: UserDefaults = .standard) {
        self.defaults = defaults
        model = TranslationModel(client: client)
        detectedLanguage = CaptureLanguage.detect(String(text.prefix(512)))
        input = text; self.notice = notice
        source = .automatic; target = .automatic
        selectedProviderID = defaults.string(forKey: Self.selectedProviderKey).flatMap(UUID.init(uuidString:))
    }

    /// 在翻译面板手动切换后端模型：若当前已有译文或失败态且原文有效，立即使用新模型重译。
    func selectProvider(_ id: UUID?) {
        guard id != selectedProviderID else { return }
        let shouldRetranslate = valid && (!model.output.isEmpty || !model.results.isEmpty || model.phase != .idle)
        selectedProviderID = id
        if shouldRetranslate {
            model.stop()
            run()
        }
    }
    var effectiveSource: CaptureLanguage { source == .automatic ? detectedLanguage : source }
    var effectiveTarget: CaptureLanguage { target == .automatic ? Self.preferredTarget(for: effectiveSource) : target }
    static var configuredTarget: CaptureLanguage {
        let language = CaptureLanguage(rawValue: UserDefaults.standard.string(forKey: "capture.translation.target") ?? "")
        return language.flatMap { CaptureLanguage.targets.contains($0) ? $0 : nil } ?? .chinese
    }
    static func preferredTarget(for source: CaptureLanguage) -> CaptureLanguage {
        let preferred = configuredTarget
        return preferred == source ? (source == .english ? .chinese : .english) : preferred
    }
    private var recognizedBlocks: [OCRBlock]?
    func loadOriginal(from desktop: DesktopTranslation) {
        model.stop()
        notice = ""
        input = desktop.original.map(\.text).joined(separator: "\n")
        source = desktop.sourceLanguage
        target = desktop.targetLanguage
        recognizedBlocks = desktop.original
        let translated = desktop.translatedBlocks
        if !translated.isEmpty {
            model.showResult(translated)
            recordTranslation()
        }
    }

    var exceedsLimit: Bool { recognizedBlocks == nil && input.count > Self.limit }
    var valid: Bool { !exceedsLimit && !input.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty }

    static func clipboardText(from board: NSPasteboard) -> (text: String, notice: String) {
        let change = board.changeCount
        let types = board.types ?? []
        let marked = types.contains { type in
            ["concealed", "transient", "password", "autogenerated"].contains { type.rawValue.localizedCaseInsensitiveContains($0) }
        }
        guard !marked, ClipCapturePolicy.permits(types: types.map(\.rawValue),
            reportedSource: board.string(forType: ImagePasteboard.sourceType), frontApp: nil,
            exclusions: [], secureInput: IsSecureEventInputEnabled()) else {
            return ("", "已跳过受保护的剪贴板内容。")
        }
        guard !types.contains(.fileURL), let text = board.string(forType: .string),
              !text.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty else {
            return ("", "剪贴板中没有可翻译的文字。")
        }
        guard board.changeCount == change else { return ("", "剪贴板内容已变化，请重试。") }
        return (text, "")
    }

    func pasteAndTranslate(from board: NSPasteboard = .general) {
        let result = Self.clipboardText(from: board)
        notice = result.notice
        guard !result.text.isEmpty else { return }
        input = result.text
        run()
    }

    func clear() {
        input = ""
        recognizedBlocks = nil
        notice = ""
        model.stop()
    }

    func cancel() {
        model.cancelPending()
        if !model.output.isEmpty { recordTranslation() }
    }

    func run() {
        guard valid, model.phase != .working, model.phase != .recognizing else { return }
        notice = ""
        model.run(recognizedBlocks ?? [OCRBlock(text: input, rect: .zero)], source: effectiveSource, target: effectiveTarget,
                  preferredProviderID: selectedProviderID) { [weak self] in
            self?.recordTranslation()
        }
    }

    private func recordTranslation() {
        var recent = history
        let source = effectiveSource, target = effectiveTarget
        let duplicate = recent.firstIndex { $0.input == input && $0.source == source && $0.target == target }
        let id = duplicate.map { recent.remove(at: $0).id } ?? UUID()
        recent.insert(TranslationHistoryItem(id: id, source: source, target: target,
                                             input: input, output: model.translatedText, date: .now), at: 0)
        history = Array(recent.prefix(15))
    }

    func restore(_ item: TranslationHistoryItem) {
        model.stop()
        notice = ""
        recognizedBlocks = nil
        input = item.input
        source = item.source
        target = item.target
        model.showResult([OCRBlock(text: item.output, rect: .zero)])
    }

    func clearHistory() {
        history.removeAll()
    }

    func useTranslationAsSource(_ blocks: [OCRBlock]? = nil) {
        let output = blocks ?? model.output
        guard !output.isEmpty else { return }
        let translatedLanguage = effectiveTarget
        let originalLanguage = source == .automatic ? detectedLanguage : source
        let translatedBlocks = recognizedBlocks == nil ? nil : output
        input = output.map(\.text).joined(separator: "\n")
        recognizedBlocks = translatedBlocks
        source = translatedLanguage
        target = originalLanguage == .automatic ? Self.preferredTarget(for: source) : originalLanguage
        if originalLanguage == .automatic { notice = "未能识别原文语言，请确认回译的目标语言。" }
    }
}

struct TextTranslationView: View {
    @ObservedObject var editor: TextTranslator
    @ObservedObject var model: TranslationModel
    @ObservedObject var aiStore = AIServiceStore.shared
    let settings: () -> Void
    let closeTitle: String?
    let close: () -> Void
    @State private var focusInput = false
    @State private var sourceTextHeight: CGFloat = AutoGrowingTranslationTextView.minEditorHeight
    @State private var copyFeedback: String?
    @State private var swapHovered = false
    @State private var showsHistory = false
    @Environment(\.displayScale) private var scale

    private var translating: Bool { model.phase == .working || model.phase == .recognizing }

    private var selectedProvider: AIProvider? {
        guard let id = editor.selectedProviderID else { return nil }
        return aiStore.configuration.providers.first { $0.id == id }
    }

    private var backendButtonLabel: String {
        if let selectedProvider {
            let modelName = selectedProvider.model.trimmingCharacters(in: .whitespacesAndNewlines)
            return modelName.isEmpty ? selectedProvider.name : "\(selectedProvider.name) · \(modelName)"
        }
        let queue = aiStore.configuration.translationQueue
        if queue.count == 1, let first = queue.first {
            let modelName = first.model.trimmingCharacters(in: .whitespacesAndNewlines)
            return modelName.isEmpty ? "自动 · \(first.name)" : "自动 · \(first.name) (\(modelName))"
        }
        if queue.count > 1 {
            return "自动 · \(aiStore.configuration.translationRouting.rawValue) (\(queue.count))"
        }
        return "选择翻译模型"
    }

    var body: some View {
        VStack(alignment: .leading, spacing: 8) {
            ScrollView {
                VStack(alignment: .leading, spacing: 8) {
                    sourceCard
                    languageBar
                    if model.results.isEmpty {
                        resultCard(id: "result", title: "译文", blocks: model.output, error: nil)
                    } else {
                        ForEach(model.results) { item in
                            resultCard(id: item.id.uuidString, title: item.name, blocks: item.blocks, error: item.error)
                        }
                    }
                }
                .padding(.bottom, 2)
            }
            .frame(maxWidth: .infinity, maxHeight: .infinity)
            if editor.exceedsLimit {
                HandworkStatusBanner(tone: .danger, message: "请将原文分段至每段 \(TextTranslator.limit) 字以内。")
            }
            if !editor.notice.isEmpty { HandworkStatusBanner(message: editor.notice) }
            if case .failed(let reason) = model.phase { HandworkStatusBanner(tone: .danger, message: reason) }
            footer
        }.padding(closeTitle == nil ? 0 : 12)
        .frame(minWidth: 420, minHeight: 320)
        .foregroundStyle(HandworkStyle.textPrimary).background(HandworkStyle.canvas).tint(HandworkStyle.accent)
        .onAppear { focusInput = editor.input.isEmpty }
        .onChange(of: model.output) { copyFeedback = nil }
        .task(id: copyFeedback) {
            guard copyFeedback != nil else { return }
            do { try await Task.sleep(for: .seconds(1.5)) } catch { return }
            copyFeedback = nil
        }
    }

    private var languageBar: some View {
        HandworkCard(padding: 8) {
            HStack(spacing: 7) {
                TranslationLanguageMenu(title: "原文", selection: $editor.source, choices: CaptureLanguage.allCases)
                    .layoutPriority(1)
                Button {
                    let original = editor.effectiveSource
                    editor.source = editor.effectiveTarget
                    editor.target = original
                } label: {
                    Image(systemName: "arrow.left.arrow.right").font(.system(size: 12, weight: .semibold))
                        .foregroundStyle(HandworkStyle.inkAccent).frame(width: 28, height: 28)
                        .background(HandworkStyle.softAccent, in: Circle())
                        .overlay {
                            Circle().strokeBorder(HandworkStyle.accent.opacity(swapHovered ? 0.65 : 0.25),
                                                  lineWidth: HandworkStyle.hairline(scale)).allowsHitTesting(false)
                        }
                        .contentShape(Circle())
                }
                .buttonStyle(.plain).onHover { swapHovered = $0 }.accessibilityLabel("交换语言")
                .opacity(editor.effectiveSource == .automatic ? 0.5 : 1)
                .help(editor.effectiveSource == .automatic ? "请选择原文语言后交换" : "交换语言").disabled(editor.effectiveSource == .automatic)
                TranslationLanguageMenu(title: "译文", selection: $editor.target, choices: CaptureLanguage.allCases, automatic: "自动选择")
                    .layoutPriority(1)
                Spacer(minLength: 2)
                Button { showsHistory.toggle() } label: {
                    ViewThatFits(in: .horizontal) {
                        HStack(spacing: 4) {
                            Text("历史")
                            if !editor.history.isEmpty { HandworkBadge(text: String(editor.history.count), tone: .accent) }
                        }.fixedSize()
                        Image(systemName: "clock.arrow.circlepath")
                    }
                }
                .buttonStyle(HandworkSecondaryButtonStyle()).controlSize(.small).help("翻译历史")
                .accessibilityLabel("历史").accessibilityValue("\(editor.history.count) 条")
                .popover(isPresented: $showsHistory, arrowEdge: .bottom) { TranslationHistoryPopover(editor: editor) }
                Button { editor.pasteAndTranslate() } label: {
                    ViewThatFits(in: .horizontal) {
                        Label("粘贴并翻译", systemImage: "clipboard").fixedSize()
                        Image(systemName: "clipboard")
                    }
                }
                .buttonStyle(HandworkSecondaryButtonStyle()).controlSize(.small)
                .accessibilityLabel("粘贴并翻译").help("粘贴并翻译")
                Button { editor.clear(); focusInput = true } label: { Image(systemName: "eraser") }
                    .buttonStyle(HandworkGhostIconButtonStyle()).controlSize(.small)
                    .accessibilityLabel("清空").help("清空").disabled(editor.input.isEmpty && editor.notice.isEmpty && model.phase == .idle)
            }
        }
    }

    private var sourceCard: some View {
        HandworkCard(padding: 12) {
            VStack(alignment: .leading, spacing: 6) {
                AutoGrowingTranslationTextView(
                    text: $editor.input,
                    isFocused: $focusInput,
                    measuredHeight: $sourceTextHeight,
                    placeholder: model.phase == .recognizing ? "" : "输入或粘贴原文",
                    onSubmit: { editor.run() }
                )
                .frame(maxWidth: .infinity)
                .frame(height: sourceTextHeight)
                HStack {
                    if editor.source == .automatic, editor.effectiveSource != .automatic {
                        Text("识别为 " + editor.effectiveSource.name)
                    }
                    Spacer()
                    Text("\(editor.input.count) 字").accessibilityLabel("原文字数 \(editor.input.count)")
                }.font(HandworkStyle.micro).foregroundStyle(editor.exceedsLimit ? HandworkStyle.dangerInk : HandworkStyle.textSecondary)
            }
        }
        .overlay {
            HandworkStyle.shape(HandworkStyle.Radius.card)
                .strokeBorder(focusInput ? HandworkStyle.accent.opacity(0.48) : .clear, lineWidth: 1)
                .allowsHitTesting(false)
        }
    }

    private func resultCard(id: String, title: String, blocks: [OCRBlock], error: String?) -> some View {
        let text = blocks.map(\.text).joined(separator: "\n")
        return HandworkCard(padding: 12) {
            VStack(alignment: .leading, spacing: 8) {
                HStack {
                    Text(verbatim: title).font(HandworkStyle.cardTitle).accessibilityAddTraits(.isHeader)
                    if translating && blocks.isEmpty && error == nil { ProgressView().controlSize(.small) }
                    Spacer()
                    if !blocks.isEmpty {
                        Button {
                            if case .copied = CaptureTextCopy.write(text, to: .general) { copyFeedback = id }
                            else { editor.notice = "复制失败，请重试。" }
                        } label: { Image(systemName: copyFeedback == id ? "checkmark" : "doc.on.doc") }
                            .accessibilityLabel("复制译文").help("复制译文")
                        Button {
                            editor.useTranslationAsSource(blocks)
                            focusInput = true
                        } label: { Image(systemName: "arrow.uturn.left") }
                            .accessibilityLabel("设为原文").help("将译文设为原文")
                    }
                }.buttonStyle(HandworkGhostIconButtonStyle()).controlSize(.small)
                if let error {
                    Text(verbatim: error).font(HandworkStyle.caption).foregroundStyle(HandworkStyle.dangerInk)
                } else if !text.isEmpty {
                    Text(verbatim: text).font(.system(size: 15)).lineSpacing(3).textSelection(.enabled)
                        .frame(maxWidth: .infinity, alignment: .leading).accessibilityLabel("翻译结果")
                }
            }
        }
    }

    private var footer: some View {
        HandworkCard(padding: 8) {
            HStack(spacing: 8) {
                if let closeTitle {
                    Button(closeTitle, action: close).buttonStyle(HandworkSecondaryButtonStyle()).keyboardShortcut(.escape)
                        .fixedSize()
                }
                backendMenu
                Button(action: settings) {
                    ViewThatFits(in: .horizontal) {
                        Label("翻译设置", systemImage: "slider.horizontal.3").fixedSize()
                        Image(systemName: "slider.horizontal.3")
                    }
                }
                .buttonStyle(HandworkSecondaryButtonStyle()).controlSize(.small)
                .accessibilityLabel("翻译设置").help("翻译设置")
                Spacer(minLength: 2)
                if translating {
                    Button("取消", action: editor.cancel).buttonStyle(HandworkSecondaryButtonStyle())
                } else {
                    Button(action: editor.run) {
                        HStack(spacing: 8) {
                            Label("翻译", systemImage: "character.bubble")
                            translateKeycap
                        }
                    }
                    .buttonStyle(HandworkPrimaryButtonStyle()).fixedSize().disabled(!editor.valid)
                    .accessibilityLabel("翻译").keyboardShortcut(.return, modifiers: .command).help("翻译（⌘↩）")
                }
            }
            .padding(.horizontal, 4)
        }
    }

    private var backendMenu: some View {
        Menu {
            Button {
                editor.selectProvider(nil)
            } label: {
                let isAuto = selectedProvider == nil
                let routing = aiStore.configuration.translationRouting.rawValue
                Label("自动（按翻译设置 · \(routing)）", systemImage: isAuto ? "checkmark" : "sparkles")
            }
            if !aiStore.configuration.providers.isEmpty {
                Divider()
                ForEach(aiStore.configuration.providers) { provider in
                    let isSelected = selectedProvider?.id == provider.id
                    let modelName = provider.model.trimmingCharacters(in: .whitespacesAndNewlines)
                    let title = modelName.isEmpty ? provider.name : "\(provider.name) · \(modelName)"
                    Button {
                        editor.selectProvider(provider.id)
                    } label: {
                        if isSelected {
                            Label(title, systemImage: "checkmark")
                        } else {
                            Text(title)
                        }
                    }
                }
            }
            Divider()
            Button("管理 AI 服务与模型…", action: settings)
        } label: {
            HStack(spacing: 5) {
                Image(systemName: "cpu")
                    .font(.system(size: 11, weight: .medium))
                    .foregroundStyle(selectedProvider == nil ? HandworkStyle.textSecondary : HandworkStyle.inkAccent)
                Text(backendButtonLabel)
                    .font(.system(size: 12, weight: .medium))
                    .lineLimit(1)
                    .truncationMode(.tail)
                    .frame(maxWidth: 190, alignment: .leading)
                Image(systemName: "chevron.down")
                    .font(.system(size: 9, weight: .semibold))
                    .foregroundStyle(HandworkStyle.textSecondary)
            }
            .padding(.horizontal, 9)
            .frame(height: 26)
            .background(HandworkStyle.surfaceElevated, in: HandworkStyle.shape(HandworkStyle.Radius.button))
            .overlay {
                HandworkStyle.shape(HandworkStyle.Radius.button)
                    .strokeBorder(HandworkStyle.strokeStrong, lineWidth: HandworkStyle.hairline(scale))
            }
        }
        .menuStyle(.borderlessButton)
        .menuIndicator(.hidden)
        .frame(minWidth: 76, maxWidth: 245, alignment: .leading)
        .accessibilityLabel("翻译后端模型")
        .accessibilityValue(backendButtonLabel)
        .help(backendButtonLabel)
    }

    private var translateKeycap: some View {
        let shape = HandworkStyle.shape(4)
        return Text(verbatim: "⌘↩").font(.system(size: 10, weight: .semibold, design: .monospaced))
            .foregroundStyle(editor.valid ? HandworkStyle.onAccent : HandworkStyle.textTertiary)
            .padding(.horizontal, 4).frame(height: 16).fixedSize()
            .background(HandworkStyle.onAccent.opacity(0.18), in: shape)
            .overlay { shape.strokeBorder(HandworkStyle.onAccent.opacity(0.28), lineWidth: HandworkStyle.hairline(scale)) }
            .accessibilityHidden(true)
    }


}

private struct TranslationHistoryPopover: View {
    @ObservedObject var editor: TextTranslator
    @Environment(\.dismiss) private var dismiss

    var body: some View {
        VStack(spacing: 0) {
            HandworkSectionHeader(title: "最近翻译") {
                Button("清空", action: editor.clearHistory)
                    .buttonStyle(HandworkSecondaryButtonStyle()).controlSize(.small)
                    .disabled(editor.history.isEmpty)
            }
            .padding(12)
            HandworkDivider()
            if editor.history.isEmpty {
                HandworkEmptyState(symbol: "clock.arrow.circlepath", title: "暂无翻译记录")
                    .frame(maxHeight: .infinity)
            } else {
                ScrollView {
                    LazyVStack(spacing: 6) {
                        ForEach(editor.history) { item in
                            TranslationHistoryRow(item: item) {
                                editor.restore(item)
                                dismiss()
                            }
                        }
                    }
                    .padding(8)
                }
            }
        }
        .frame(width: 360, height: 340)
        .background(HandworkStyle.surface)
    }
}

private struct TranslationHistoryRow: View {
    let item: TranslationHistoryItem
    let select: () -> Void
    @State private var hovered = false
    @State private var copyFeedback: CaptureTextCopy?

    var body: some View {
        Button(action: select) {
            VStack(alignment: .leading, spacing: 4) {
                HStack(spacing: 8) {
                    HandworkBadge(text: "\(item.source.name) → \(item.target.name)", tone: .accent)
                    Text(item.date.formatted(date: Calendar.current.isDateInToday(item.date) ? .omitted : .abbreviated,
                                             time: .shortened))
                        .font(HandworkStyle.micro).foregroundStyle(HandworkStyle.textSecondary)
                }
                Text(verbatim: item.input).font(HandworkStyle.caption).foregroundStyle(HandworkStyle.textSecondary)
                Text(verbatim: item.output).font(HandworkStyle.bodyFont).foregroundStyle(HandworkStyle.textPrimary)
            }
            .lineLimit(1).frame(maxWidth: .infinity, alignment: .leading)
            .padding(.trailing, 30).padding(9)
            .background(hovered ? HandworkStyle.softAccent : HandworkStyle.surfaceElevated,
                        in: HandworkStyle.shape(HandworkStyle.Radius.button))
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain).accessibilityHint("回填原文和译文")
        .overlay(alignment: .trailing) {
            Button { copyFeedback = CaptureTextCopy.write(item.output, to: .general) } label: {
                switch copyFeedback {
                case nil: Label("复制译文", systemImage: "doc.on.doc")
                case .copied: Label("已复制", systemImage: "checkmark").foregroundStyle(HandworkStyle.inkAccent)
                default: Label("复制失败", systemImage: "exclamationmark.circle").foregroundStyle(HandworkStyle.dangerInk)
                }
            }
            .labelStyle(.iconOnly).buttonStyle(HandworkGhostIconButtonStyle()).controlSize(.small)
            .help(copyFeedback?.message ?? "复制译文").padding(.trailing, 6)
        }
        .onHover { hovered = $0 }
        .task(id: copyFeedback) {
            guard copyFeedback != nil else { return }
            do { try await Task.sleep(for: .seconds(1.5)) } catch { return }
            copyFeedback = nil
        }
    }
}

struct TranslationLanguageMenu: View {
    let title: String
    @Binding var selection: CaptureLanguage
    let choices: [CaptureLanguage]
    var automatic = "自动识别"
    @State private var open = false
    var body: some View {
        Button {
            open = true
        } label: {
            HStack(spacing: 5) {
                Text(selection == .automatic ? automatic : selection.name).lineLimit(1)
                Image(systemName: "chevron.down").font(.system(size: 9))
            }
        }
        .buttonStyle(HandworkSecondaryButtonStyle()).controlSize(.small)
        .accessibilityLabel(title).accessibilityValue(selection == .automatic ? automatic : selection.name)
        .help(title + " · " + (selection == .automatic ? automatic : selection.name))
        .popover(isPresented: $open) {
            TranslationLanguageList(selection: selection, choices: choices, automatic: automatic) {
                selection = $0
                open = false
            }
        }
    }
}

struct TranslationLanguageList: View {
    let selection: CaptureLanguage
    let choices: [CaptureLanguage]
    let automatic: String
    let choose: (CaptureLanguage) -> Void
    @State private var query = ""

    @State private var highlighted: CaptureLanguage?
    @FocusState private var searching: Bool

    var body: some View {
        let matches = CaptureLanguage.matching(query, in: choices, automatic: automatic)
        let current = highlighted.flatMap { matches.contains($0) ? $0 : nil } ?? matches.first
        return VStack(spacing: 6) {
            HStack(spacing: 6) {
                Image(systemName: "magnifyingglass").foregroundStyle(HandworkStyle.textSecondary)
                TextField("中文、英文或语言代码", text: $query)
                    .textFieldStyle(.plain).focused($searching)
                    .onSubmit { if let current { choose(current) } }
                    .onKeyPress(.upArrow) { move(-1, in: matches, from: current) }
                    .onKeyPress(.downArrow) { move(1, in: matches, from: current) }
                if !query.isEmpty {
                    Button { query = ""; searching = true } label: {
                        Image(systemName: "xmark.circle.fill").foregroundStyle(HandworkStyle.textSecondary)
                    }.buttonStyle(.plain).accessibilityLabel("清空搜索")
                }
            }
            .padding(.horizontal, 8).frame(height: 30)
            .background(HandworkStyle.surfaceElevated, in: HandworkStyle.shape(HandworkStyle.Radius.button))
            ScrollViewReader { proxy in
                ScrollView {
                    LazyVStack(alignment: .leading, spacing: 1) {
                        ForEach(matches) { language in
                            Button { choose(language) } label: {
                                HStack(spacing: 6) {
                                    Image(systemName: "checkmark").opacity(language == selection ? 1 : 0)
                                        .foregroundStyle(HandworkStyle.inkAccent)
                                    Text(language == .automatic ? automatic : language.name).layoutPriority(1)
                                    Spacer()
                                    if language != .automatic {
                                        Text(language.englishName).lineLimit(1).foregroundStyle(HandworkStyle.textSecondary)
                                    }
                                }.padding(.horizontal, 6).padding(.vertical, 5).contentShape(Rectangle())
                            }
                            .buttonStyle(.plain).accessibilityAddTraits(language == selection ? .isSelected : [])
                            .background(language == current ? HandworkStyle.softAccent : Color.clear,
                                        in: HandworkStyle.shape(HandworkStyle.Radius.button))
                            .id(language.id)
                        }
                        if matches.isEmpty {
                            Text("没有匹配的语言").foregroundStyle(HandworkStyle.textSecondary).padding(8)
                        }
                    }
                }
                .onAppear {
                    searching = true
                    highlighted = selection
                    proxy.scrollTo(selection.id, anchor: .center)
                }
                .onChange(of: query) {
                    highlighted = query.isEmpty ? selection : matches.first
                    if let highlighted { proxy.scrollTo(highlighted.id, anchor: query.isEmpty ? .center : .top) }
                }
                .onChange(of: highlighted) {
                    if let highlighted { proxy.scrollTo(highlighted.id) }
                }
            }
        }
        .padding(10).frame(width: 285, height: 345)
        .foregroundStyle(HandworkStyle.textPrimary).background(HandworkStyle.surface)
    }

    private func move(_ delta: Int, in matches: [CaptureLanguage], from current: CaptureLanguage?) -> KeyPress.Result {
        guard (NSApp.keyWindow?.firstResponder as? NSTextView)?.hasMarkedText() != true,
              let current, let index = matches.firstIndex(of: current) else { return .ignored }
        highlighted = matches[min(matches.count - 1, max(0, index + delta))]
        return .handled
    }
}

/// 翻译原文自适应输入框：随内容向下自动展开，最多显示 20 行，超过 20 行才显示纤细滚动条。
struct AutoGrowingTranslationTextView: NSViewRepresentable {
    static let editorFont = NSFont.systemFont(ofSize: 15)
    static let verticalInset: CGFloat = 4
    static let minVisibleLines = 3
    static let maxVisibleLines = 20

    static var lineHeight: CGFloat {
        let manager = NSLayoutManager()
        return max(18, ceil(manager.defaultLineHeight(for: editorFont)))
    }

    static var minEditorHeight: CGFloat {
        ceil(lineHeight * CGFloat(minVisibleLines)) + verticalInset * 2
    }

    static var maxEditorHeight: CGFloat {
        ceil(lineHeight * CGFloat(maxVisibleLines)) + verticalInset * 2
    }

    /// 根据内容实际渲染高度返回输入框目标高度及是否需要显示垂直滚动条。
    static func clampedHeight(for contentHeight: CGFloat) -> (height: CGFloat, showsScroller: Bool) {
        let showsScroller = contentHeight > maxEditorHeight + 0.5
        let clamped = min(max(contentHeight, minEditorHeight), maxEditorHeight)
        return (clamped, showsScroller)
    }

    @Binding var text: String
    @Binding var isFocused: Bool
    @Binding var measuredHeight: CGFloat
    var placeholder: String
    var onSubmit: () -> Void

    final class GrowingTextView: NSTextView {
        var onSubmit: (() -> Void)?
        var onFocusChange: ((Bool) -> Void)?

        override func becomeFirstResponder() -> Bool {
            let ok = super.becomeFirstResponder()
            if ok { onFocusChange?(true) }
            return ok
        }

        override func resignFirstResponder() -> Bool {
            let ok = super.resignFirstResponder()
            if ok { onFocusChange?(false) }
            return ok
        }

        override func keyDown(with event: NSEvent) {
            let mods = event.modifierFlags.intersection(.deviceIndependentFlagsMask)
            if mods == .command, (event.keyCode == 36 || event.keyCode == 76) {
                onSubmit?()
                return
            }
            super.keyDown(with: event)
        }
    }

    final class PlaceholderField: NSTextField {
        override func hitTest(_ point: NSPoint) -> NSView? { nil }
    }

    final class ContainerView: NSView {
        let scrollView = NSScrollView()
        let textView = GrowingTextView()
        let placeholderField = PlaceholderField(labelWithString: "")
        var onWidthChange: (() -> Void)?
        private var lastWidth: CGFloat = 0

        override init(frame frameRect: NSRect) {
            super.init(frame: frameRect)
            scrollView.translatesAutoresizingMaskIntoConstraints = false
            scrollView.drawsBackground = false
            scrollView.borderType = .noBorder
            scrollView.hasHorizontalScroller = false
            scrollView.hasVerticalScroller = false
            scrollView.autohidesScrollers = true
            HandworkSlimScrollInstaller.apply(to: scrollView)

            textView.isEditable = true
            textView.isSelectable = true
            textView.isRichText = false
            textView.importsGraphics = false
            textView.allowsUndo = true
            textView.drawsBackground = false
            textView.font = AutoGrowingTranslationTextView.editorFont
            textView.textColor = HandworkStyle.nsTextPrimary
            textView.insertionPointColor = HandworkStyle.nsAccent
            textView.textContainerInset = NSSize(width: 0, height: AutoGrowingTranslationTextView.verticalInset)
            textView.isHorizontallyResizable = false
            textView.isVerticallyResizable = true
            textView.autoresizingMask = [.width]
            textView.textContainer?.widthTracksTextView = true
            textView.textContainer?.containerSize = NSSize(width: 0, height: CGFloat.greatestFiniteMagnitude)
            textView.setAccessibilityLabel("翻译原文")
            scrollView.documentView = textView

            placeholderField.font = AutoGrowingTranslationTextView.editorFont
            placeholderField.textColor = HandworkStyle.nsTextTertiary
            placeholderField.isEditable = false
            placeholderField.isSelectable = false
            placeholderField.drawsBackground = false
            placeholderField.isBezeled = false
            placeholderField.translatesAutoresizingMaskIntoConstraints = false
            placeholderField.setAccessibilityElement(false)

            addSubview(scrollView)
            addSubview(placeholderField)
            NSLayoutConstraint.activate([
                scrollView.leadingAnchor.constraint(equalTo: leadingAnchor),
                scrollView.trailingAnchor.constraint(equalTo: trailingAnchor),
                scrollView.topAnchor.constraint(equalTo: topAnchor),
                scrollView.bottomAnchor.constraint(equalTo: bottomAnchor),
                placeholderField.leadingAnchor.constraint(equalTo: leadingAnchor, constant: 5),
                placeholderField.topAnchor.constraint(equalTo: topAnchor, constant: AutoGrowingTranslationTextView.verticalInset)
            ])
        }

        required init?(coder: NSCoder) { nil }

        override func layout() {
            super.layout()
            if abs(bounds.width - lastWidth) > 0.5 {
                lastWidth = bounds.width
                onWidthChange?()
            }
        }
    }

    @MainActor
    final class Coordinator: NSObject, NSTextViewDelegate {
        var parent: AutoGrowingTranslationTextView
        weak var container: ContainerView?
        private var updatingFromSwiftUI = false
        private var pendingHeight: CGFloat?

        init(parent: AutoGrowingTranslationTextView) {
            self.parent = parent
        }

        func textDidChange(_ notification: Notification) {
            guard !updatingFromSwiftUI, let textView = container?.textView else { return }
            let nextText = textView.string
            if parent.text != nextText {
                parent.text = nextText
            }
            updatePlaceholderAndHeight()
        }

        func syncFromParent(_ container: ContainerView) {
            self.container = container
            container.textView.onSubmit = parent.onSubmit
            container.textView.onFocusChange = { [weak self, weak container] focused in
                DispatchQueue.main.async {
                    guard let self, let container, self.container === container,
                          (container.window?.firstResponder === container.textView) == focused,
                          self.parent.isFocused != focused else { return }
                    self.parent.isFocused = focused
                }
            }
            container.onWidthChange = { [weak self] in
                self?.updatePlaceholderAndHeight()
            }
            container.placeholderField.stringValue = parent.placeholder

            if container.textView.string != parent.text, container.textView.markedRange().length == 0 {
                updatingFromSwiftUI = true
                container.textView.string = parent.text
                updatingFromSwiftUI = false
            }
            if parent.isFocused, let window = container.window, window.firstResponder !== container.textView {
                window.makeFirstResponder(container.textView)
            }
            updatePlaceholderAndHeight()
        }

        func updatePlaceholderAndHeight() {
            guard let container else { return }
            let textView = container.textView
            container.placeholderField.isHidden = !textView.string.isEmpty || parent.placeholder.isEmpty
            guard let layoutManager = textView.layoutManager, let textContainer = textView.textContainer else { return }
            let availableWidth = max(40, container.scrollView.contentSize.width)
            if abs(textContainer.containerSize.width - availableWidth) > 0.5 {
                textContainer.containerSize = NSSize(width: availableWidth, height: .greatestFiniteMagnitude)
            }
            layoutManager.ensureLayout(for: textContainer)
            var usedHeight = layoutManager.usedRect(for: textContainer).height
            // 末尾存在单独换行符时，usedRect 可能少算最后一行空行，补足一行高度保证输入体验自然。
            if textView.string.hasSuffix("\n") {
                usedHeight += AutoGrowingTranslationTextView.lineHeight
            }
            let totalHeight = ceil(usedHeight) + AutoGrowingTranslationTextView.verticalInset * 2
            let result = AutoGrowingTranslationTextView.clampedHeight(for: totalHeight)
            if container.scrollView.hasVerticalScroller != result.showsScroller {
                container.scrollView.hasVerticalScroller = result.showsScroller
                if result.showsScroller {
                    HandworkSlimScrollInstaller.apply(to: container.scrollView)
                }
            }
            if pendingHeight != nil { pendingHeight = result.height; return }
            guard abs(parent.measuredHeight - result.height) > 0.5 else { return }
            pendingHeight = result.height
            DispatchQueue.main.async { [weak self] in
                guard let self, let height = self.pendingHeight else { return }
                self.pendingHeight = nil
                guard self.container != nil, abs(self.parent.measuredHeight - height) > 0.5 else { return }
                self.parent.measuredHeight = height
            }
        }
    }

    func makeCoordinator() -> Coordinator { Coordinator(parent: self) }

    func makeNSView(context: Context) -> ContainerView {
        let container = ContainerView()
        container.textView.delegate = context.coordinator
        context.coordinator.syncFromParent(container)
        return container
    }

    func updateNSView(_ nsView: ContainerView, context: Context) {
        context.coordinator.parent = self
        context.coordinator.syncFromParent(nsView)
    }
}
