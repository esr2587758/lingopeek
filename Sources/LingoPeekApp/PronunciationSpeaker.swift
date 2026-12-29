import AVFAudio
import Foundation
import Observation

enum PronunciationSpeed {
    case normal, slow

    var rate: Float {
        self == .slow ? 0.28 : AVSpeechUtteranceDefaultSpeechRate
    }
}

@MainActor
protocol PronunciationSpeaking: AnyObject {
    func speak(_ text: String, speed: PronunciationSpeed, finished: @escaping @MainActor () -> Void) -> Bool
    func stop()
}

/// One voice at a time across the result panel, saved contexts, and practice.
@MainActor
@Observable
final class PronunciationPlayer {
    static let shared = PronunciationPlayer(speaker: SystemPronunciationSpeaker())
    private let speaker: any PronunciationSpeaking
    private var owner: UUID?
    private var playing: PronunciationSpeed?
    private var failed = false
    @ObservationIgnored private var requestID = UUID()

    init(speaker: any PronunciationSpeaking) {
        self.speaker = speaker
    }

    static func canRead(_ text: String) -> Bool {
        text.range(of: #"\p{Latin}"#, options: .regularExpression) != nil &&
            text.range(of: #"\p{Han}"#, options: .regularExpression) == nil
    }

    func speed(for id: UUID) -> PronunciationSpeed? { owner == id ? playing : nil }

    func error(for id: UUID) -> String? {
        guard owner == id && failed else { return nil }
        return "没有可用的英语语音。请在 macOS「系统设置」中添加英语语音后重试。"
    }

    func toggle(_ speed: PronunciationSpeed, text: String, owner id: UUID) {
        guard Self.canRead(text) else { return }
        let stopping = owner == id && playing == speed
        stopAll()
        guard !stopping else { return }
        owner = id
        playing = speed
        let request = UUID()
        requestID = request
        let started = speaker.speak(text, speed: speed) { [weak self] in
            guard let self, requestID == request else { return }
            playing = nil
            owner = nil
        }
        if !started {
            playing = nil
            failed = true
        }
    }

    func stop(owner id: UUID) {
        if owner == id { stopAll() }
    }

    func stopAll() {
        guard owner != nil else { return }
        requestID = UUID()
        if playing != nil { speaker.stop() }
        playing = nil
        owner = nil
        failed = false
    }
}

/// Create the speech engine only after an explicit playback request.
@MainActor
final class SystemPronunciationSpeaker: NSObject, PronunciationSpeaking, AVSpeechSynthesizerDelegate {
    private lazy var synthesizer: AVSpeechSynthesizer = {
        let synthesizer = AVSpeechSynthesizer()
        synthesizer.delegate = self
        return synthesizer
    }()
    private var current: AVSpeechUtterance?
    private var completion: (@MainActor () -> Void)?

    static func utterance(for text: String, speed: PronunciationSpeed) -> AVSpeechUtterance? {
        let english = AVSpeechSynthesisVoice.speechVoices().filter {
            $0.language.split(separator: "-").first == "en" &&
                !$0.voiceTraits.contains(.isNoveltyVoice) && !$0.voiceTraits.contains(.isPersonalVoice)
        }
        guard let voice = english.first(where: { $0.language == "en-US" }) ?? english.first else { return nil }
        let utterance = AVSpeechUtterance(string: text)
        utterance.voice = voice
        utterance.rate = speed.rate
        return utterance
    }

    func speak(_ text: String, speed: PronunciationSpeed, finished: @escaping @MainActor () -> Void) -> Bool {
        guard let utterance = Self.utterance(for: text, speed: speed) else { return false }
        current = utterance
        completion = finished
        synthesizer.speak(utterance)
        return true
    }

    func stop() {
        guard current != nil else { return }
        current = nil
        completion = nil
        synthesizer.stopSpeaking(at: .immediate)
    }

    nonisolated func speechSynthesizer(_ synthesizer: AVSpeechSynthesizer, didFinish utterance: AVSpeechUtterance) {
        complete(ObjectIdentifier(utterance))
    }

    nonisolated func speechSynthesizer(_ synthesizer: AVSpeechSynthesizer, didCancel utterance: AVSpeechUtterance) {
        complete(ObjectIdentifier(utterance))
    }

    private nonisolated func complete(_ id: ObjectIdentifier) {
        Task { @MainActor [weak self] in
            guard let self, let current, ObjectIdentifier(current) == id else { return }
            self.current = nil
            let action = completion
            completion = nil
            action?()
        }
    }
}
