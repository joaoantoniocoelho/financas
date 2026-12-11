import AVFoundation
import Speech

/// Speech to text for the chat's field, with the system's recognizer for Brazilian Portuguese.
/// The audio stays on the device whenever the system can recognize it there.
@MainActor
final class Dictation: ObservableObject {
    @Published private(set) var isRecording = false
    @Published var errorMessage: String?

    private let recognizer = SFSpeechRecognizer(locale: Locale(identifier: "pt-BR"))
    private let engine = AVAudioEngine()
    private var request: SFSpeechAudioBufferRecognitionRequest?
    private var task: SFSpeechRecognitionTask?
    /// Tells one recording from the next, so a result that arrives late never writes over the field.
    private var session = 0

    /// What was already in the field, followed by what was said.
    nonisolated static func merged(base: String, spoken: String) -> String {
        let base = base.trimmingCharacters(in: .whitespacesAndNewlines)
        let spoken = spoken.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !base.isEmpty else { return spoken }
        guard !spoken.isEmpty else { return base }
        return base + " " + spoken
    }

    /// Starts listening. `onText` receives everything heard so far each time it changes.
    func start(onText: @escaping @MainActor (String) -> Void) async {
        guard !isRecording else { return }
        errorMessage = nil
        guard await Self.isAuthorized() else {
            errorMessage = "permita o microfone e o reconhecimento de fala nos ajustes do sistema."
            return
        }
        guard let recognizer, recognizer.isAvailable else {
            errorMessage = "o ditado não está disponível agora."
            return
        }
        do {
            #if os(iOS)
            let audio = AVAudioSession.sharedInstance()
            try audio.setCategory(.record, mode: .measurement, options: .duckOthers)
            try audio.setActive(true, options: .notifyOthersOnDeactivation)
            #endif
            let request = SFSpeechAudioBufferRecognitionRequest()
            request.shouldReportPartialResults = true
            if recognizer.supportsOnDeviceRecognition { request.requiresOnDeviceRecognition = true }
            let input = engine.inputNode
            input.removeTap(onBus: 0)
            input.installTap(onBus: 0, bufferSize: 1024, format: input.outputFormat(forBus: 0)) { buffer, _ in
                request.append(buffer)
            }
            engine.prepare()
            try engine.start()
            self.request = request
            session += 1
            let current = session
            isRecording = true
            task = recognizer.recognitionTask(with: request) { [weak self] result, error in
                let text = result?.bestTranscription.formattedString
                let finished = error != nil || result?.isFinal == true
                Task { @MainActor in
                    guard let self, self.isRecording, self.session == current else { return }
                    if let text { onText(text) }
                    if finished { self.stop() }
                }
            }
        } catch {
            stop()
            errorMessage = "não consegui ouvir agora."
        }
    }

    func stop() {
        guard isRecording || request != nil else { return }
        isRecording = false
        engine.stop()
        engine.inputNode.removeTap(onBus: 0)
        request?.endAudio()
        request = nil
        task?.finish()
        task = nil
        #if os(iOS)
        try? AVAudioSession.sharedInstance().setActive(false, options: .notifyOthersOnDeactivation)
        #endif
    }

    private static func isAuthorized() async -> Bool {
        let speech = await withCheckedContinuation { continuation in
            SFSpeechRecognizer.requestAuthorization { continuation.resume(returning: $0 == .authorized) }
        }
        guard speech else { return false }
        return await AVCaptureDevice.requestAccess(for: .audio)
    }
}
