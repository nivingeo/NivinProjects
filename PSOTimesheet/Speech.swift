import Foundation
import Speech
import AVFoundation

/// Press-and-hold dictation: start() when the mic is pressed, finish() when it's let go.
@MainActor
final class Dictation: ObservableObject {
    @Published var listening = false
    @Published var partial = ""

    private let recognizer = SFSpeechRecognizer(locale: Locale(identifier: "en-US"))
    private let engine = AVAudioEngine()
    private var request: SFSpeechAudioBufferRecognitionRequest?
    private var task: SFSpeechRecognitionTask?
    private var heard: [String] = []
    private var done: (([String]) -> Void)?
    private var failed: ((String) -> Void)?

    /// Asks for speech and microphone access the first time. Returns a reason when it can't listen.
    func prepare() async -> String? {
        let speech = await withCheckedContinuation { (c: CheckedContinuation<SFSpeechRecognizerAuthorizationStatus, Never>) in
            SFSpeechRecognizer.requestAuthorization { c.resume(returning: $0) }
        }
        if speech != .authorized { return "Allow Speech Recognition for PSO Timesheet in the iPhone's Settings to use the mic." }
        let mic: Bool
        if #available(iOS 17.0, *) { mic = await AVAudioApplication.requestRecordPermission() }
        else { mic = await withCheckedContinuation { c in AVAudioSession.sharedInstance().requestRecordPermission { c.resume(returning: $0) } } }
        if !mic { return "Allow the Microphone for PSO Timesheet in the iPhone's Settings to use the mic." }
        if recognizer?.isAvailable != true { return "Speech recognition isn't available right now. Check the internet connection, or type the entry." }
        return nil
    }

    func start(done: @escaping ([String]) -> Void, failed: @escaping (String) -> Void) {
        guard !listening, let recognizer else { return }
        self.done = done
        self.failed = failed
        heard = []
        partial = ""
        do {
            let session = AVAudioSession.sharedInstance()
            try session.setCategory(.record, mode: .measurement, options: .duckOthers)
            try session.setActive(true, options: .notifyOthersOnDeactivation)
            let req = SFSpeechAudioBufferRecognitionRequest()
            req.shouldReportPartialResults = true
            req.taskHint = .dictation
            request = req
            let input = engine.inputNode
            input.removeTap(onBus: 0)
            input.installTap(onBus: 0, bufferSize: 1024, format: input.outputFormat(forBus: 0)) { buf, _ in req.append(buf) }
            engine.prepare()
            try engine.start()
            listening = true
            task = recognizer.recognitionTask(with: req) { [weak self] result, error in
                Task { @MainActor in
                    guard let self else { return }
                    if let result {
                        self.partial = result.bestTranscription.formattedString
                        self.heard = [result.bestTranscription.formattedString] +
                            result.transcriptions.map { $0.formattedString }.filter { $0 != result.bestTranscription.formattedString }
                        if result.isFinal { self.deliver() }
                    } else if error != nil {
                        self.deliver()
                    }
                }
            }
        } catch {
            stopAudio()
            failed("The mic couldn't start (\(error.localizedDescription)).")
        }
    }

    /// The mic was let go: stop listening and hand back what was heard.
    func finish() {
        guard listening else { return }
        request?.endAudio()
        stopAudio()
        // Give the recognizer a moment for its final result.
        DispatchQueue.main.asyncAfter(deadline: .now() + 1.2) { [weak self] in self?.deliver() }
    }

    func cancel() {
        task?.cancel()
        stopAudio()
        done = nil
        failed = nil
        listening = false
    }

    private func stopAudio() {
        if engine.isRunning { engine.stop() }
        engine.inputNode.removeTap(onBus: 0)
        try? AVAudioSession.sharedInstance().setActive(false, options: .notifyOthersOnDeactivation)
    }

    private func deliver() {
        guard let d = done else { return }
        done = nil
        let f = failed
        failed = nil
        listening = false
        task?.cancel()
        task = nil
        request = nil
        stopAudio()
        let h = heard.filter { !$0.trimmingCharacters(in: .whitespaces).isEmpty }
        if h.isEmpty { f?("I didn't catch that. Hold the mic while you speak.") } else { d(h) }
    }
}
