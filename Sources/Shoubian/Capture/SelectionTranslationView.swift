import AppKit
import AVFAudio
import SwiftUI

struct SelectionResultView: View {
    @ObservedObject var editor: TextTranslator
    @ObservedObject var model: TranslationModel
    let state: SelectionPanelState
    @ObservedObject var speech: SelectionSpeech
    let issue: SelectionIssue?
    let board: NSPasteboard
    let settings: () -> Void
    let close: () -> Void
    let resize: (CGFloat) -> Void
    @State private var contentHeight: CGFloat = 0
    private let toolbarHeight: CGFloat = 34

    var body: some View {
        VStack(spacing: 0) {
            HStack(spacing: 0) {
                if issue == nil || state.pinned {
                    Button { state.pinned.toggle() } label: {
                        HandworkIcon("pin", size: 12.5, weight: state.pinned ? .semibold : .regular)
                            .rotationEffect(.degrees(state.pinned ? 0 : 32))
                    }
                    .buttonStyle(ReaderIconStyle(selected: state.pinned))
                    .accessibilityLabel(state.pinned ? "取消固定" : "固定翻译框")
                    .help(state.pinned ? "取消固定" : "固定翻译框")
                }
                Color.clear.contentShape(Rectangle()).gesture(WindowDragGesture())
                Button(action: close) { HandworkIcon("x", size: 12.5, weight: .medium) }
                    .buttonStyle(ReaderIconStyle()).accessibilityLabel("关闭").help("关闭")
            }.padding(.horizontal, 10).frame(height: toolbarHeight)

            GeometryReader { viewport in
                ScrollView(.vertical) {
                    VStack(alignment: .leading, spacing: 7) {
                        if let issue {
                            Text(issue.message).font(.system(size: 14)).padding(.horizontal, 6)
                            if issue == .permission {
                                Button("打开辅助功能设置") { close(); PermissionState.openAccessibilitySettings() }
                            }
                        } else {
                            sourceCard
                            languageBar
                            results
                        }
                    }
                    .padding(.horizontal, 10).padding(.bottom, 10)
                    .frame(maxWidth: .infinity, alignment: .leading).fixedSize(horizontal: false, vertical: true)
                    .onGeometryChange(for: CGFloat.self) { ceil($0.size.height) } action: { height in
                        contentHeight = height
                        resize(height + toolbarHeight)
                    }
                }
                .scrollBounceBehavior(.basedOnSize)
                .scrollIndicators(contentHeight > viewport.size.height + 1 ? .automatic : .hidden)
            }
        }
        .foregroundStyle(HandworkStyle.textPrimary)
        .background(HandworkStyle.surfaceElevated)
        .handworkSlimScrollbars()
    }

    private var languageBar: some View {
        HStack(spacing: 0) {
            languageButton(source: true)
            Button {
                speech.stop()
                editor.useTranslationAsSource()
                editor.run()
            } label: { HandworkIcon("arrow-left-right", size: 12.5, weight: .medium) }
                .buttonStyle(ReaderIconStyle())
                .disabled(model.output.isEmpty || editor.effectiveSource == .automatic)
                .accessibilityLabel("交换原文和译文").help("交换原文与译文并重新翻译")
            languageButton(source: false)
        }
        .padding(.horizontal, 5).frame(height: 32)
        .background(cardFill, in: RoundedRectangle(cornerRadius: 8))
    }

    private func languageButton(source: Bool) -> some View {
        let chooser: SelectionPanelState.Chooser = source ? .source : .target
        let language = source ? editor.source : editor.target
        let automatic = source ? "自动检测" : "自动选择"
        let label = language == .automatic ? (source ? automatic : editor.effectiveTarget.name) : language.name
        return Button { state.chooser = chooser } label: {
            HStack(spacing: 6) {
                Text(label).font(.system(size: 12.5, weight: .medium))
                HandworkIcon("chevron-down", size: 9.5, weight: .semibold).foregroundStyle(.secondary)
            }.frame(maxWidth: .infinity, minHeight: 28).contentShape(Rectangle())
        }
        .buttonStyle(.plain).accessibilityLabel(source ? "原文语言" : "译文语言").accessibilityValue(label)
        .help(source ? "切换原文语言" : "切换译文语言")
        .popover(isPresented: showing(chooser)) {
            TranslationLanguageList(selection: language, choices: CaptureLanguage.allCases, automatic: automatic) { choice in
                state.chooser = nil
                guard choice != language else { return }
                speech.stop()
                if source { editor.source = choice } else { editor.target = choice }
                editor.run()
            }
        }
    }

    @ViewBuilder private var results: some View {
        if model.results.isEmpty {
            if !model.translatedText.isEmpty {
                textCard(model.translatedText, section: "translation", title: "译文", language: editor.effectiveTarget)
            } else if model.phase == .working {
                loading("正在翻译…")
            }
        } else {
            ForEach(model.results) { result in
                if !result.text.isEmpty {
                    textCard(result.text, section: result.id.uuidString, title: result.name, language: editor.effectiveTarget)
                } else if let error = result.error {
                    VStack(alignment: .leading, spacing: 6) {
                        serviceName(result.name)
                        Text(error).foregroundStyle(HandworkStyle.dangerInk)
                    }.modifier(ReaderCard())
                } else if model.phase == .working { loading(result.name) }
            }
        }
        if case .failed(let reason) = model.phase {
            VStack(alignment: .leading, spacing: 8) {
                Text(reason).foregroundStyle(HandworkStyle.dangerInk)
                HStack { Button("重试", action: editor.run); Button("翻译设置…", action: settings) }
            }.modifier(ReaderCard())
        }
    }

    private func loading(_ name: String) -> some View {
        HStack(spacing: 8) { ProgressView().controlSize(.small); Text(name).foregroundStyle(.secondary) }
            .modifier(ReaderCard())
    }

    private func serviceName(_ name: String) -> some View {
        HStack(spacing: 6) {
            HandworkIcon("languages", size: 13.5, weight: .medium).foregroundStyle(HandworkStyle.inkAccent)
            Text(verbatim: name).font(.system(size: 12.5, weight: .semibold))
        }
    }

    private func retranslate() {
        guard editor.valid else { return }
        speech.stop()
        editor.run()
    }

    private var sourceCard: some View {
        let language = editor.effectiveSource
        let needsRetranslate = model.phase == .idle && model.results.isEmpty && model.translatedText.isEmpty && editor.valid
        return VStack(alignment: .leading, spacing: 7) {
            SelectionSourceEditor(text: $editor.input, language: language, onSubmit: retranslate)
            if editor.exceedsLimit {
                Text("请将原文分段至每段 \(TextTranslator.limit) 字以内。")
                    .font(.system(size: 11.5))
                    .foregroundStyle(HandworkStyle.dangerInk)
            }
            HStack(spacing: 2) {
                let playing = speech.speaking == "source"
                Button { speech.toggle(editor.input, language: language, section: "source") } label: {
                    HandworkIcon(playing ? "square" : "volume-2", size: 12.5)
                }
                .buttonStyle(ReaderIconStyle(selected: playing))
                .disabled(editor.input.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty)
                .accessibilityLabel(playing ? "停止朗读原文" : "朗读原文").help(playing ? "停止朗读" : "朗读原文")

                Button { state.chooser = .voice("source") } label: { HandworkIcon("chevron-down", size: 9.5) }
                    .buttonStyle(ReaderIconStyle(small: true))
                    .accessibilityLabel("切换原文声音").help("切换朗读声音")
                    .popover(isPresented: showing(.voice("source"))) {
                        SelectionVoiceList(language: language, speech: speech) { voice in
                            speech.choose(voice, language: language, text: editor.input, section: "source")
                            state.chooser = nil
                        }
                    }
                ReaderCopyButton(text: editor.input, role: "原文", board: board).padding(.leading, 5)
                if editor.source == .automatic, language != .automatic {
                    Text("识别为 " + language.name)
                        .font(.system(size: 10.5, weight: .medium)).foregroundStyle(HandworkStyle.textSecondary)
                        .padding(.horizontal, 7).padding(.vertical, 3)
                        .background(HandworkStyle.surface.opacity(0.8), in: Capsule())
                        .padding(.leading, 6)
                }
                if speech.unavailable == "source" {
                    Text("此语言没有可用的系统声音").font(.caption).foregroundStyle(.secondary)
                }
                Spacer(minLength: 0)
                Button(action: retranslate) {
                    HStack(spacing: 4) {
                        HandworkIcon("refresh-cw", size: 10.5, weight: .semibold)
                        Text("重新翻译")
                            .font(.system(size: 11.5, weight: .medium))
                    }
                    .padding(.horizontal, 8)
                    .frame(height: 23)
                    .foregroundStyle(needsRetranslate ? HandworkStyle.onAccent : HandworkStyle.textSecondary)
                    .background(
                        needsRetranslate ? HandworkStyle.accent : Color.primary.opacity(0.06),
                        in: RoundedRectangle(cornerRadius: 6, style: .continuous)
                    )
                }
                .buttonStyle(.plain)
                .disabled(!editor.valid || model.phase == .working)
                .opacity(!editor.valid || model.phase == .working ? 0.45 : 1)
                .accessibilityLabel("重新翻译")
                .help("重新翻译（回车或 ⌘↩，⇧↩ 换行）")
            }.frame(height: 23)
        }.modifier(ReaderCard())
    }

    private func textCard(_ text: String, section: String, title: String?, language: CaptureLanguage) -> some View {
        VStack(alignment: .leading, spacing: 7) {
            if let title { serviceName(title) }
            SelectionPassageView(text: text, language: language)
            HStack(spacing: 2) {
                let role = title == nil ? "原文" : "译文"
                let playing = speech.speaking == section
                Button { speech.toggle(text, language: language, section: section) } label: {
                    HandworkIcon(playing ? "square" : "volume-2", size: 12.5)
                }
                .buttonStyle(ReaderIconStyle(selected: playing))
                .accessibilityLabel((playing ? "停止朗读" : "朗读") + role).help(playing ? "停止朗读" : "朗读" + role)

                Button { state.chooser = .voice(section) } label: { HandworkIcon("chevron-down", size: 9.5) }
                    .buttonStyle(ReaderIconStyle(small: true))
                    .accessibilityLabel("切换" + role + "声音").help("切换朗读声音")
                    .popover(isPresented: showing(.voice(section))) {
                        SelectionVoiceList(language: language, speech: speech) { voice in
                            speech.choose(voice, language: language, text: text, section: section)
                            state.chooser = nil
                        }
                    }
                ReaderCopyButton(text: text, role: role, board: board).padding(.leading, 5)
                if title == nil, editor.source == .automatic, language != .automatic {
                    Text("识别为 " + language.name)
                        .font(.system(size: 10.5, weight: .medium)).foregroundStyle(HandworkStyle.textSecondary)
                        .padding(.horizontal, 7).padding(.vertical, 3)
                        .background(HandworkStyle.surface.opacity(0.8), in: Capsule())
                        .padding(.leading, 6)
                }
                if speech.unavailable == section {
                    Text("此语言没有可用的系统声音").font(.caption).foregroundStyle(.secondary)
                }
                Spacer(minLength: 0)
            }.frame(height: 23)
        }.modifier(ReaderCard())
    }

    private func showing(_ chooser: SelectionPanelState.Chooser) -> Binding<Bool> {
        Binding(get: { state.chooser == chooser }, set: { show in
            if show { state.chooser = chooser }
            else if state.chooser == chooser { state.chooser = nil }
        })
    }
}

// 支持在划词翻译框中直接编辑原文，高度随行数自适应（最多十行，超出后滚动），回车或 ⌘↩ 触发重新翻译。
struct SelectionSourceEditor: View {
    @Binding var text: String
    let language: CaptureLanguage
    let onSubmit: () -> Void

    private var sizingText: String {
        if text.isEmpty { return " " }
        return text.hasSuffix("\n") ? text + " " : text
    }

    var body: some View {
        Text(verbatim: sizingText)
            .font(.system(size: 15))
            .lineSpacing(3)
            .lineLimit(SelectionPassageView.lineLimit)
            .frame(maxWidth: .infinity, alignment: .leading)
            .fixedSize(horizontal: false, vertical: true)
            .hidden()
            .accessibilityHidden(true)
            .overlay {
                SelectionSourceTextView(text: $text, language: language, onSubmit: onSubmit)
            }
            .overlay(alignment: .topLeading) {
                if text.isEmpty {
                    Text("输入要翻译的文字…")
                        .font(.system(size: 15))
                        .foregroundStyle(HandworkStyle.textSecondary)
                        .allowsHitTesting(false)
                        .accessibilityHidden(true)
                }
            }
            .environment(\.layoutDirection, language.isRightToLeft ? .rightToLeft : .leftToRight)
    }
}

private struct SelectionSourceTextView: NSViewRepresentable {
    @Binding var text: String
    let language: CaptureLanguage
    let onSubmit: () -> Void

    func makeCoordinator() -> Coordinator { Coordinator(self) }

    func makeNSView(context: Context) -> NSScrollView {
        let scroll = NSScrollView()
        scroll.drawsBackground = false
        scroll.borderType = .noBorder
        scroll.hasVerticalScroller = true
        scroll.hasHorizontalScroller = false
        scroll.autohidesScrollers = true

        let textView = SelectionEditableTextView()
        textView.delegate = context.coordinator
        textView.onSubmit = { context.coordinator.submit() }
        textView.isEditable = true
        textView.isSelectable = true
        textView.isRichText = false
        textView.importsGraphics = false
        textView.allowsUndo = true
        textView.drawsBackground = false
        textView.isAutomaticQuoteSubstitutionEnabled = false
        textView.isAutomaticDashSubstitutionEnabled = false
        textView.isAutomaticTextReplacementEnabled = false
        textView.isHorizontallyResizable = false
        textView.isVerticallyResizable = true
        textView.autoresizingMask = [.width]
        textView.textContainerInset = .zero
        textView.textContainer?.lineFragmentPadding = 0
        textView.textContainer?.widthTracksTextView = true
        textView.setAccessibilityLabel("原文")
        textView.applyTypography(rtl: language.isRightToLeft)
        textView.string = text
        textView.applyTypography(rtl: language.isRightToLeft)

        scroll.documentView = textView
        HandworkSlimScrollInstaller.apply(to: scroll)
        return scroll
    }

    func updateNSView(_ scrollView: NSScrollView, context: Context) {
        context.coordinator.parent = self
        HandworkSlimScrollInstaller.apply(to: scrollView)
        guard let textView = scrollView.documentView as? SelectionEditableTextView else { return }
        let rtl = language.isRightToLeft
        let direction: NSWritingDirection = rtl ? .rightToLeft : .leftToRight
        if textView.baseWritingDirection != direction {
            textView.applyTypography(rtl: rtl)
        }
        if !context.coordinator.updating, !textView.hasMarkedText(), textView.string != text {
            textView.string = text
            textView.applyTypography(rtl: rtl)
        }
    }

    @MainActor
    final class Coordinator: NSObject, NSTextViewDelegate {
        var parent: SelectionSourceTextView
        var updating = false

        init(_ parent: SelectionSourceTextView) {
            self.parent = parent
        }

        func submit() {
            parent.onSubmit()
        }

        func textDidChange(_ notification: Notification) {
            guard let textView = notification.object as? NSTextView else { return }
            let value = textView.string
            guard parent.text != value else { return }
            updating = true
            parent.text = value
            updating = false
        }

        func textView(_ textView: NSTextView, doCommandBy commandSelector: Selector) -> Bool {
            if commandSelector == #selector(NSResponder.insertNewline(_:)) {
                let flags = NSApp.currentEvent?.modifierFlags.intersection(.deviceIndependentFlagsMask) ?? []
                if flags.contains(.shift) || flags.contains(.option) {
                    return false
                }
                parent.onSubmit()
                return true
            }
            return false
        }
    }
}

final class SelectionEditableTextView: NSTextView {
    var onSubmit: (() -> Void)?

    override func acceptsFirstMouse(for event: NSEvent?) -> Bool { true }

    func applyTypography(rtl: Bool) {
        let style = NSMutableParagraphStyle()
        style.lineSpacing = 3
        style.baseWritingDirection = rtl ? .rightToLeft : .leftToRight
        let attributes: [NSAttributedString.Key: Any] = [
            .font: NSFont.systemFont(ofSize: 15),
            .foregroundColor: NSColor.labelColor,
            .paragraphStyle: style
        ]
        font = .systemFont(ofSize: 15)
        textColor = .labelColor
        insertionPointColor = .labelColor
        defaultParagraphStyle = style
        baseWritingDirection = style.baseWritingDirection
        typingAttributes = attributes
        if let storage = textStorage, storage.length > 0 {
            storage.addAttributes(attributes, range: NSRange(location: 0, length: storage.length))
        }
    }

    override func performKeyEquivalent(with event: NSEvent) -> Bool {
        guard window?.firstResponder === self, !hasMarkedText() else {
            return super.performKeyEquivalent(with: event)
        }
        let mods = event.modifierFlags.intersection(.deviceIndependentFlagsMask)
        if mods == .command, event.keyCode == 36 || event.keyCode == 76 {
            onSubmit?()
            return true
        }
        // 非激活悬浮面板在宿主应用前台时不会经过主菜单，主动转发标准编辑快捷键。
        if mods == .command, let key = event.charactersIgnoringModifiers?.lowercased() {
            switch key {
            case "a": selectAll(nil); return true
            case "c": copy(nil); return true
            case "x": cut(nil); return true
            case "v": pasteAsPlainText(nil); return true
            case "z": undoManager?.undo(); return true
            default: break
            }
        }
        if mods == [.command, .shift], event.charactersIgnoringModifiers?.lowercased() == "z" {
            undoManager?.redo()
            return true
        }
        return super.performKeyEquivalent(with: event)
    }
}

// 让系统按实际字体、行距和列宽排出十行。短文直接展示，长文的滚动区域保留完整可选文本。
struct SelectionPassageView: View {
    let text: String
    let language: CaptureLanguage
    static let lineLimit = 10

    private var paragraph: some View {
        Text(verbatim: text).font(.system(size: 15)).lineSpacing(3)
            .frame(maxWidth: .infinity, alignment: .leading)
    }

    var body: some View {
        paragraph.lineLimit(Self.lineLimit).fixedSize(horizontal: false, vertical: true)
            .hidden().accessibilityHidden(true)
            .overlay(alignment: .topLeading) {
                ViewThatFits(in: .vertical) {
                    paragraph.fixedSize(horizontal: false, vertical: true).textSelection(.enabled)
                    ScrollView(.vertical) {
                        paragraph.fixedSize(horizontal: false, vertical: true).textSelection(.enabled)
                    }.scrollBounceBehavior(.basedOnSize)
                }
            }
            .environment(\.layoutDirection, language.isRightToLeft ? .rightToLeft : .leftToRight)
    }
}

private let cardFill = Color.primary.opacity(0.045)

private struct ReaderCard: ViewModifier {
    func body(content: Content) -> some View {
        content.padding(.horizontal, 12).padding(.vertical, 10)
            .frame(maxWidth: .infinity, alignment: .leading)
            .background(cardFill, in: RoundedRectangle(cornerRadius: 9, style: .continuous))
    }
}

private struct ReaderIconStyle: ButtonStyle {
    var selected = false
    var small = false
    @Environment(\.isEnabled) private var enabled
    func makeBody(configuration: Configuration) -> some View {
        Icon(configuration: configuration, selected: selected, small: small).opacity(enabled ? 1 : 0.35)
    }

    private struct Icon: View {
        let configuration: ButtonStyle.Configuration
        let selected, small: Bool
        @State private var hovered = false
        var body: some View {
            configuration.label.font(.system(size: small ? 9 : 13, weight: .medium))
                .foregroundStyle(selected ? Color(nsColor: .systemBlue) : HandworkStyle.textSecondary)
                .frame(width: small ? 18 : 26, height: 24)
                .background(selected || hovered || configuration.isPressed
                            ? (selected ? Color(nsColor: .systemBlue).opacity(0.12) : Color.primary.opacity(0.08)) : .clear,
                            in: RoundedRectangle(cornerRadius: 5))
                .contentShape(Rectangle()).onHover { hovered = $0 }
        }
    }
}

private struct ReaderCopyButton: View {
    let text: String
    let role: String
    let board: NSPasteboard
    @State private var feedback: CaptureTextCopy?

    var body: some View {
        Button { feedback = CaptureTextCopy.write(text, to: board) } label: {
            switch feedback {
            case .copied: HandworkIcon("check", size: 12.5)
            case nil: HandworkIcon("copy", size: 12.5)
            default: HandworkIcon("circle-alert", size: 12.5)
            }
        }
        .buttonStyle(ReaderIconStyle(selected: (feedback?.count ?? 0) > 0))
        .accessibilityLabel("复制" + role).help(feedback.map { $0.count > 0 ? "已复制" : "复制失败" } ?? "复制" + role)
        .onChange(of: text) { feedback = nil }
        .task(id: feedback) {
            guard feedback != nil else { return }
            do { try await Task.sleep(for: .seconds(1.3)) } catch { return }
            feedback = nil
        }
    }
}

private struct SelectionVoiceList: View {
    let language: CaptureLanguage
    @ObservedObject var speech: SelectionSpeech
    let choose: (AVSpeechSynthesisVoice?) -> Void
    @State private var voices = [AVSpeechSynthesisVoice]()

    var body: some View {
        let preferred = speech.preferences[SelectionSpeech.languageTag(for: language)]
        VStack(alignment: .leading, spacing: 3) {
            row("系统默认", detail: nil, checked: !voices.contains { $0.identifier == preferred }) { choose(nil) }
            Divider()
            if voices.isEmpty {
                Text("此语言没有可用的系统声音").font(.caption).foregroundStyle(.secondary).padding(6)
            } else {
                ScrollView {
                    LazyVStack(spacing: 1) {
                        ForEach(voices, id: \.identifier) { voice in
                            let region = Locale(identifier: voice.language).region?.identifier
                            let location = region.flatMap { Locale(identifier: "zh-Hans").localizedString(forRegionCode: $0) }
                            let quality = voice.quality == .premium ? "高级" : (voice.quality == .enhanced ? "增强" : "")
                            row(voice.name, detail: [location ?? "", quality].filter { !$0.isEmpty }.joined(separator: " · "),
                                checked: preferred == voice.identifier) { choose(voice) }
                        }
                    }
                }.frame(height: min(244, CGFloat(voices.count) * 27))
            }
        }.padding(8).frame(width: 235)
        .onAppear { voices = SelectionSpeech.voices(for: language) }
    }

    private func row(_ name: String, detail: String?, checked: Bool, choose: @escaping () -> Void) -> some View {
        Button(action: choose) {
            HStack(spacing: 6) {
                HandworkIcon("check", size: 11.5).opacity(checked ? 1 : 0)
                Text(verbatim: name).lineLimit(1)
                Spacer()
                if let detail { Text(verbatim: detail).font(.caption).foregroundStyle(.secondary) }
            }.padding(.horizontal, 5).frame(height: 26).contentShape(Rectangle())
        }.buttonStyle(.plain).accessibilityAddTraits(checked ? .isSelected : [])
    }
}
