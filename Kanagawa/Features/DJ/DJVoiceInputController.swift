@preconcurrency import AVFAudio
import Foundation
import Observation
@preconcurrency import Speech

@MainActor
@Observable
final class DJVoiceInputController {
    private(set) var isListening = false
    private(set) var errorMessage: String?

    @ObservationIgnored private var audioEngine: AVAudioEngine?
    @ObservationIgnored private var recognitionRequest: SFSpeechAudioBufferRecognitionRequest?
    @ObservationIgnored private var recognitionTask: SFSpeechRecognitionTask?
    @ObservationIgnored private var silenceStopTask: Task<Void, Never>?
    @ObservationIgnored private var onFinishedListening: ((String) -> Void)?
    @ObservationIgnored private var onListeningStateChanged: ((Bool) -> Void)?
    @ObservationIgnored private var latestTranscript = ""

    func toggleListening(
        onListeningChanged: @escaping @MainActor (Bool) -> Void,
        onPartialTranscript: @escaping @MainActor (String) -> Void,
        onCompleted: @escaping @MainActor (String) -> Void
    ) {
        if isListening {
            stopListening(emitCompletion: true)
            return
        }
        startListening(
            onListeningChanged: onListeningChanged,
            onPartialTranscript: onPartialTranscript,
            onCompleted: onCompleted
        )
    }

    func stopListening(emitCompletion: Bool = false) {
        silenceStopTask?.cancel()
        silenceStopTask = nil

        if let engine = audioEngine {
            engine.inputNode.removeTap(onBus: 0)
            engine.stop()
        }
        audioEngine = nil

        recognitionRequest?.endAudio()
        recognitionRequest = nil

        recognitionTask?.cancel()
        recognitionTask = nil

        #if os(iOS)
        try? AVAudioSession.sharedInstance().setCategory(.playback, mode: .default)
        try? AVAudioSession.sharedInstance().setActive(true)
        #endif

        let wasListening = isListening
        isListening = false
        if wasListening {
            onListeningStateChanged?(false)
        }

        let transcript = latestTranscript.trimmingCharacters(in: .whitespacesAndNewlines)
        let completion = onFinishedListening
        onFinishedListening = nil
        onListeningStateChanged = nil
        latestTranscript = ""

        if emitCompletion, !transcript.isEmpty {
            completion?(transcript)
        }
    }

    private func startListening(
        onListeningChanged: @escaping @MainActor (Bool) -> Void,
        onPartialTranscript: @escaping @MainActor (String) -> Void,
        onCompleted: @escaping @MainActor (String) -> Void
    ) {
        errorMessage = nil
        latestTranscript = ""
        onFinishedListening = onCompleted
        onListeningStateChanged = onListeningChanged

        Task { [weak self] in
            guard let self else { return }
            let granted = await self.requestPermissions()
            guard granted else {
                self.errorMessage = "Microphone or speech permission is required to talk to the DJ."
                self.onFinishedListening = nil
                self.onListeningStateChanged = nil
                return
            }
            self.beginRecognitionSession(
                onListeningChanged: onListeningChanged,
                onPartialTranscript: onPartialTranscript
            )
        }
    }

    private func beginRecognitionSession(
        onListeningChanged: @escaping @MainActor (Bool) -> Void,
        onPartialTranscript: @escaping @MainActor (String) -> Void
    ) {
        guard let recognizer = SFSpeechRecognizer(), recognizer.isAvailable else {
            errorMessage = "Speech recognition is currently unavailable."
            onFinishedListening = nil
            onListeningStateChanged = nil
            return
        }

        do {
            #if os(iOS)
            let session = AVAudioSession.sharedInstance()
            try session.setCategory(.playAndRecord, mode: .spokenAudio, options: [.duckOthers, .defaultToSpeaker, .allowBluetoothHFP])
            try session.setActive(true, options: .notifyOthersOnDeactivation)
            #endif

            let engine = AVAudioEngine()
            let request = SFSpeechAudioBufferRecognitionRequest()
            request.shouldReportPartialResults = true

            let inputNode = engine.inputNode
            let inputFormat = inputNode.outputFormat(forBus: 0)
            guard inputFormat.sampleRate > 0, inputFormat.channelCount > 0 else {
                errorMessage = "No microphone input is available."
                return
            }

            inputNode.removeTap(onBus: 0)
            inputNode.installTap(onBus: 0, bufferSize: 1024, format: inputFormat) { buffer, _ in
                request.append(buffer)
            }

            engine.prepare()
            try engine.start()

            self.audioEngine = engine
            self.recognitionRequest = request
            self.isListening = true
            onListeningChanged(true)

            // Auto-stop if user says nothing within 5 seconds of tapping mic.
            scheduleSilenceStop(after: 5.0)

            self.recognitionTask = recognizer.recognitionTask(with: request) { [weak self] result, error in
                let formatted = result?.bestTranscription.formattedString
                let isFinal = result?.isFinal ?? false
                let errorText = error?.localizedDescription
                Task { @MainActor [weak self] in
                    guard let self, self.isListening else { return }
                    if let formatted {
                        self.latestTranscript = formatted
                        onPartialTranscript(formatted)
                        if !formatted.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty {
                            self.scheduleSilenceStop(after: 1.45)
                        }
                    }
                    if isFinal {
                        self.stopListening(emitCompletion: true)
                    } else if let errorText, self.latestTranscript.isEmpty {
                        self.errorMessage = errorText
                        self.stopListening(emitCompletion: false)
                    }
                }
            }
        } catch {
            errorMessage = error.localizedDescription
            stopListening(emitCompletion: false)
        }
    }

    private func scheduleSilenceStop(after seconds: TimeInterval) {
        silenceStopTask?.cancel()
        silenceStopTask = Task { [weak self] in
            try? await Task.sleep(for: .seconds(seconds))
            guard let self, !Task.isCancelled, self.isListening else { return }
            self.stopListening(emitCompletion: true)
        }
    }

    private func requestPermissions() async -> Bool {
        let speechStatus = await withCheckedContinuation { continuation in
            SFSpeechRecognizer.requestAuthorization { status in
                continuation.resume(returning: status)
            }
        }
        guard speechStatus == .authorized else { return false }

        #if os(iOS)
        return await AVAudioApplication.requestRecordPermission()
        #else
        let audioStatus = AVCaptureDevice.authorizationStatus(for: .audio)
        switch audioStatus {
        case .authorized:
            return true
        case .notDetermined:
            return await AVCaptureDevice.requestAccess(for: .audio)
        default:
            return false
        }
        #endif
    }
}
