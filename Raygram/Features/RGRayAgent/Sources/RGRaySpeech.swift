import Foundation
import Speech
import AVFoundation

@MainActor
final class RGRaySpeech: NSObject, AVSpeechSynthesizerDelegate {
    private let speaker = AVSpeechSynthesizer()
    private var engine: AVAudioEngine?
    private var recognition: SFSpeechRecognitionTask?
    private var recognizer: SFSpeechRecognizer?
    private var generation = 0
    private var expiry: Task<Void, Never>?
    private(set) var recording = false
    private var previousAudio: (AVAudioSession.Category, AVAudioSession.Mode, AVAudioSession.CategoryOptions)?
    var changed: (() -> Void)?
    var active: Bool { recording || speaker.isSpeaking }

    func speak(_ text: String) {
        stop()
        speaker.delegate = self
        let utterance = AVSpeechUtterance(string: String(text.prefix(6000)))
        utterance.voice = AVSpeechSynthesisVoice(language: Locale.preferredLanguages.first ?? Locale.current.identifier)
        speaker.speak(utterance)
        changed?()
    }

    nonisolated func speechSynthesizer(_ synthesizer: AVSpeechSynthesizer, didFinish utterance: AVSpeechUtterance) {
        Task { @MainActor [weak self] in self?.changed?() }
    }

    func stop() {
        generation += 1
        expiry?.cancel()
        expiry = nil
        recording = false
        speaker.stopSpeaking(at: .immediate)
        recognition?.cancel()
        recognition = nil
        recognizer = nil
        if let engine {
            engine.stop()
            engine.inputNode.removeTap(onBus: 0)
            self.engine = nil
        }
        if let previousAudio {
            let session = AVAudioSession.sharedInstance()
            try? session.setActive(false, options: .notifyOthersOnDeactivation)
            try? session.setCategory(previousAudio.0, mode: previousAudio.1, options: previousAudio.2)
            self.previousAudio = nil
        }
        changed?()
    }

    func dictate(update: @escaping (String?) -> Void) {
        stop()
        let token = generation
        recording = true
        changed?()
        SFSpeechRecognizer.requestAuthorization { [weak self] status in
            Task { @MainActor [weak self] in
                guard let self, self.generation == token else { return }
                guard status == .authorized, let recognizer = SFSpeechRecognizer(locale: Locale(identifier: Locale.preferredLanguages.first ?? Locale.current.identifier)),
                      recognizer.supportsOnDeviceRecognition else { self.stop(); update(nil); return }
                self.recognizer = recognizer
                let completion: @Sendable (Bool) -> Void = { [weak self] granted in
                    Task { @MainActor [weak self] in
                        guard let self, self.generation == token else { return }
                        guard granted else { self.stop(); update(nil); return }
                        do { try self.start(token: token, update: update) }
                        catch { self.stop(); update(nil) }
                    }
                }
                if #available(iOS 17.0, *) { AVAudioApplication.requestRecordPermission(completionHandler: completion) }
                else { AVAudioSession.sharedInstance().requestRecordPermission(completion) }
            }
        }
    }

    private func start(token: Int, update: @escaping (String?) -> Void) throws {
        guard let recognizer, recognizer.supportsOnDeviceRecognition else { stop(); update(nil); return }
        let session = AVAudioSession.sharedInstance()
        previousAudio = (session.category, session.mode, session.categoryOptions)
        try session.setCategory(.record, mode: .measurement)
        try session.setActive(true)
        let engine = AVAudioEngine()
        let node = engine.inputNode
        let format = node.outputFormat(forBus: 0)
        guard format.channelCount > 0, format.sampleRate > 0 else {
            stop(); update(nil); return
        }
        let request = SFSpeechAudioBufferRecognitionRequest()
        request.requiresOnDeviceRecognition = true
        request.shouldReportPartialResults = true
        node.installTap(onBus: 0, bufferSize: 1024, format: format) { buffer, _ in request.append(buffer) }
        self.engine = engine
        recognition = recognizer.recognitionTask(with: request) { [weak self] result, error in
            Task { @MainActor [weak self] in
                guard let self, self.generation == token else { return }
                if let result { update(result.bestTranscription.formattedString) }
                if result?.isFinal == true || error != nil { self.stop() }
            }
        }
        try engine.start()
        expiry = Task { @MainActor [weak self] in
            try? await Task.sleep(nanoseconds: 60_000_000_000)
            if self?.generation == token { self?.stop() }
        }
    }
}
