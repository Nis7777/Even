import AVFoundation
import Speech
import UIKit

/// Narrates one step, then listens for "next" with on-device recognition. Never listens while speaking,
/// so the app's own instruction cannot advance it. Tap always remains available.
@MainActor
final class VoiceGuide: NSObject, AVSpeechSynthesizerDelegate {
    enum Availability: Equatable { case unknown, available, denied, unsupported }

    private(set) var availability: Availability = .unknown
    var onNext: ((String) -> Void)?
    var onListeningChange: ((Bool) -> Void)?

    private let synthesizer = AVSpeechSynthesizer()
    private let engine = AVAudioEngine()
    private var recognizer: SFSpeechRecognizer?
    private var request: SFSpeechAudioBufferRecognitionRequest?
    private var task: SFSpeechRecognitionTask?
    private var token: String?
    private var lastFire = Date.distantPast
    private var observers: [NSObjectProtocol] = []

    override init() {
        super.init()
        synthesizer.delegate = self
        let center = NotificationCenter.default
        observers.append(center.addObserver(forName: AVAudioSession.interruptionNotification, object: nil, queue: .main) { [weak self] _ in
            MainActor.assumeIsolated { self?.stopListening() }
        })
        observers.append(center.addObserver(forName: UIApplication.didEnterBackgroundNotification, object: nil, queue: .main) { [weak self] _ in
            MainActor.assumeIsolated { self?.stop() }
        })
    }

    /// Requested at the first hands-free action.
    func prepare(locale: Locale = .current) async {
        let speech = await withCheckedContinuation { c in SFSpeechRecognizer.requestAuthorization { c.resume(returning: $0) } }
        let mic = await AVAudioApplication.requestRecordPermission()
        guard speech == .authorized, mic else { availability = .denied; return }
        let r = SFSpeechRecognizer(locale: locale) ?? SFSpeechRecognizer(locale: Locale(identifier: "en-US"))
        guard let r, r.supportsOnDeviceRecognition else { availability = .unsupported; return }
        recognizer = r
        availability = .available
    }

    /// Speak the step, then listen for "next" bound to `token`.
    func narrate(_ text: String, token: String, sound: Bool, listen: Bool) {
        stopListening()
        self.token = listen ? token : nil
        guard sound else { if listen { startListening() }; return }
        try? AVAudioSession.sharedInstance().setCategory(.playAndRecord, mode: .spokenAudio,
                                                         options: [.defaultToSpeaker, .allowBluetoothA2DP, .allowBluetooth, .duckOthers])
        try? AVAudioSession.sharedInstance().setActive(true)
        synthesizer.stopSpeaking(at: .immediate)
        let utterance = AVSpeechUtterance(string: text)
        utterance.voice = AVSpeechSynthesisVoice(language: Locale.current.identifier)
        synthesizer.speak(utterance)
    }

    nonisolated func speechSynthesizer(_ s: AVSpeechSynthesizer, didFinish utterance: AVSpeechUtterance) {
        Task { @MainActor in
            try? await Task.sleep(nanoseconds: 300_000_000)
            if self.token != nil { self.startListening() }
        }
    }

    private func startListening() {
        guard availability == .available, let recognizer, recognizer.isAvailable, task == nil, !synthesizer.isSpeaking else { return }
        let request = SFSpeechAudioBufferRecognitionRequest()
        request.requiresOnDeviceRecognition = true
        request.shouldReportPartialResults = true
        request.contextualStrings = ["next"]
        self.request = request
        let input = engine.inputNode
        let format = input.outputFormat(forBus: 0)
        guard format.sampleRate > 0 else { return }
        input.removeTap(onBus: 0)
        input.installTap(onBus: 0, bufferSize: 1024, format: format) { buffer, _ in request.append(buffer) }
        do {
            try AVAudioSession.sharedInstance().setCategory(.playAndRecord, mode: .measurement, options: [.defaultToSpeaker, .allowBluetooth])
            try AVAudioSession.sharedInstance().setActive(true)
            engine.prepare()
            try engine.start()
        } catch {
            input.removeTap(onBus: 0); return
        }
        onListeningChange?(true)
        task = recognizer.recognitionTask(with: request) { [weak self] result, error in
            let text = result?.bestTranscription.formattedString.lowercased() ?? ""
            Task { @MainActor in
                guard let self else { return }
                if text.split(separator: " ").last.map({ $0.hasPrefix("next") }) == true { self.fire() }
                if error != nil || result?.isFinal == true { self.stopListening() }
            }
        }
    }

    /// Debounced: one advance per token.
    private func fire() {
        guard let token, Date().timeIntervalSince(lastFire) > 1.0 else { return }
        lastFire = Date()
        self.token = nil
        stopListening()
        onNext?(token)
    }

    func stopListening() {
        task?.cancel(); task = nil
        request?.endAudio(); request = nil
        if engine.isRunning { engine.stop() }
        engine.inputNode.removeTap(onBus: 0)
        onListeningChange?(false)
    }

    func stop() {
        token = nil
        synthesizer.stopSpeaking(at: .immediate)
        stopListening()
        try? AVAudioSession.sharedInstance().setActive(false, options: .notifyOthersOnDeactivation)
    }
}
