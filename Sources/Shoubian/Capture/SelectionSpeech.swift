import AVFAudio
import SwiftUI

@MainActor
final class SelectionSpeech: NSObject, ObservableObject, AVSpeechSynthesizerDelegate {
    @Published private(set) var speaking: String?
    @Published private(set) var unavailable: String?
    @Published private(set) var preferences: [String: String]
    private let defaults: UserDefaults
    private static let preferencesKey = "capture.selection.speechVoices"
    private var synthesizer: AVSpeechSynthesizer?
    private var utterance: AVSpeechUtterance?

    init(defaults: UserDefaults = .standard) {
        self.defaults = defaults
        preferences = defaults.dictionary(forKey: Self.preferencesKey) as? [String: String] ?? [:]
        super.init()
    }

    static func languageTag(for language: CaptureLanguage) -> String {
        switch language {
        case .automatic: AVSpeechSynthesisVoice.currentLanguageCode()
        case .chinese: "zh-CN"
        default: language.rawValue == "zh-Hant" ? "zh-TW" : language.rawValue
        }
    }

    static func voices(for language: CaptureLanguage) -> [AVSpeechSynthesisVoice] {
        let tag = languageTag(for: language)
        let base = Locale.Language(identifier: tag).languageCode
        return AVSpeechSynthesisVoice.speechVoices().filter {
            Locale.Language(identifier: $0.language).languageCode == base
        }.sorted { lhs, rhs in
            if (lhs.language == tag) != (rhs.language == tag) { return lhs.language == tag }
            if lhs.quality != rhs.quality { return lhs.quality.rawValue > rhs.quality.rawValue }
            return lhs.name.localizedStandardCompare(rhs.name) == .orderedAscending
        }
    }

    func choose(_ voice: AVSpeechSynthesisVoice?, language: CaptureLanguage, text: String, section: String) {
        let key = Self.languageTag(for: language)
        preferences[key] = voice?.identifier
        defaults.set(preferences, forKey: Self.preferencesKey)
        if speaking == section { play(text, language: language, section: section) }
    }

    func toggle(_ text: String, language: CaptureLanguage, section: String) {
        if speaking == section { stop() }
        else { play(text, language: language, section: section) }
    }

    func utterance(for text: String, language: CaptureLanguage) -> AVSpeechUtterance? {
        guard !text.isEmpty else { return nil }
        let tag = Self.languageTag(for: language)
        let selectedVoice = preferences[tag].flatMap { AVSpeechSynthesisVoice(identifier: $0) }
        guard let voice = selectedVoice ?? AVSpeechSynthesisVoice(language: tag) ?? Self.voices(for: language).first else { return nil }
        let next = AVSpeechUtterance(string: text)
        next.voice = voice
        return next
    }

    private func play(_ text: String, language: CaptureLanguage, section: String) {
        stop()
        guard let next = utterance(for: text, language: language) else {
            unavailable = section
            return
        }
        let engine = synthesizer ?? AVSpeechSynthesizer()
        engine.delegate = self
        synthesizer = engine
        utterance = next
        speaking = section
        engine.speak(next)
    }

    func stop() {
        utterance = nil
        speaking = nil
        unavailable = nil
        if synthesizer?.isSpeaking == true { synthesizer?.stopSpeaking(at: .immediate) }
    }

    nonisolated func speechSynthesizer(_ synthesizer: AVSpeechSynthesizer, didFinish utterance: AVSpeechUtterance) {
        ended(utterance)
    }

    nonisolated func speechSynthesizer(_ synthesizer: AVSpeechSynthesizer, didCancel utterance: AVSpeechUtterance) {
        ended(utterance)
    }

    private nonisolated func ended(_ finished: AVSpeechUtterance) {
        Task { @MainActor [weak self] in
            guard let self, utterance === finished else { return }
            utterance = nil
            speaking = nil
        }
    }
}
