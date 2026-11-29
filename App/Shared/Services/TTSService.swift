import AVFoundation
import Combine
import Foundation
import NaturalLanguage

@MainActor
final class TTSService: NSObject, ObservableObject, AVSpeechSynthesizerDelegate {
    private let synthesizer = AVSpeechSynthesizer()
    private var activeUtteranceID: ObjectIdentifier?
    @Published private(set) var isSpeaking = false

    override init() {
        super.init()
        synthesizer.delegate = self
    }

    func speak(_ text: String, languageCode: String?, rate: Float) {
        let normalizedText = text.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !normalizedText.isEmpty else {
            stop()
            return
        }

        if synthesizer.isSpeaking || synthesizer.isPaused {
            activeUtteranceID = nil
            synthesizer.stopSpeaking(at: .immediate)
        }

        let utterance = AVSpeechUtterance(string: normalizedText)
        utterance.voice = Self.preferredVoice(for: normalizedText, requestedLanguageCode: languageCode)
        utterance.rate = min(max(rate, AVSpeechUtteranceMinimumSpeechRate), AVSpeechUtteranceMaximumSpeechRate)
        activeUtteranceID = ObjectIdentifier(utterance)
        isSpeaking = true
        synthesizer.speak(utterance)
    }

    func stop() {
        activeUtteranceID = nil
        if synthesizer.isSpeaking || synthesizer.isPaused {
            synthesizer.stopSpeaking(at: .immediate)
        }
        isSpeaking = false
    }

    nonisolated func speechSynthesizer(
        _ synthesizer: AVSpeechSynthesizer,
        didFinish utterance: AVSpeechUtterance
    ) {
        finishSpeech(for: ObjectIdentifier(utterance))
    }

    nonisolated func speechSynthesizer(
        _ synthesizer: AVSpeechSynthesizer,
        didCancel utterance: AVSpeechUtterance
    ) {
        finishSpeech(for: ObjectIdentifier(utterance))
    }

    private nonisolated func finishSpeech(for utteranceID: ObjectIdentifier) {
        Task { @MainActor [weak self] in
            guard self?.activeUtteranceID == utteranceID else { return }
            self?.activeUtteranceID = nil
            self?.isSpeaking = false
        }
    }

    private static func preferredVoice(
        for text: String,
        requestedLanguageCode: String?
    ) -> AVSpeechSynthesisVoice? {
        var languageCodes: [String] = []
        if let requestedLanguageCode = normalizedLanguageCode(requestedLanguageCode) {
            languageCodes.append(requestedLanguageCode)
        }
        if let detected = NLLanguageRecognizer.dominantLanguage(for: text)?.rawValue {
            languageCodes.append(detected)
        }
        languageCodes.append(contentsOf: Locale.preferredLanguages.prefix(1))
        languageCodes.append("en-US")

        let voices = AVSpeechSynthesisVoice.speechVoices()
        for code in languageCodes {
            let normalizedCode = code.replacingOccurrences(of: "_", with: "-")
            if let voice = AVSpeechSynthesisVoice(language: normalizedCode) {
                return voice
            }

            let baseLanguage = normalizedCode.split(separator: "-").first?.lowercased()
            if let voice = voices.first(where: {
                $0.language.lowercased() == normalizedCode.lowercased()
                    || $0.language.split(separator: "-").first?.lowercased() == baseLanguage
            }) {
                return voice
            }
        }
        return nil
    }

    private static func normalizedLanguageCode(_ languageCode: String?) -> String? {
        guard let code = languageCode?.trimmingCharacters(in: .whitespacesAndNewlines), !code.isEmpty else {
            return nil
        }
        return code.replacingOccurrences(of: "_", with: "-")
    }
}
