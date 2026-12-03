import Foundation
import Speech
import AVFoundation

// Mic → on-device speech recognition. Reads the mic as a normal shared client (no exclusive/"hog" mode,
// no voice processing), so a recorder using the same mic keeps getting the same audio.
final class Listener {
    var onWords: ([String]) -> Void = { _ in }
    var onFail: (String) -> Void = { _ in }
    private let engine = AVAudioEngine()
    private let lock = NSLock()                         // `request` is read on the audio thread
    private var request: SFSpeechAudioBufferRecognitionRequest?
    private var task: SFSpeechRecognitionTask?
    private var recognizer: SFSpeechRecognizer?
    private var running = false, started = Date(), quickFails = 0

    func start() {
        // Without these keys (bare CLI binary) macOS would kill the process on mic access.
        guard Bundle.main.object(forInfoDictionaryKey: "NSMicrophoneUsageDescription") != nil else {
            return onFail("Voice follow needs Stealth Prompter.app. Run ./mac/build.sh and open the app.")
        }
        SFSpeechRecognizer.requestAuthorization { status in
            AVCaptureDevice.requestAccess(for: .audio) { mic in
                DispatchQueue.main.async {
                    guard status == .authorized else { return self.onFail("Allow Speech Recognition for Stealth Prompter in System Settings → Privacy & Security.") }
                    guard mic else { return self.onFail("Allow Microphone for Stealth Prompter in System Settings → Privacy & Security.") }
                    self.begin()
                }
            }
        }
    }

    private func begin() {
        recognizer = SFSpeechRecognizer(locale: .current) ?? SFSpeechRecognizer(locale: Locale(identifier: "en-US"))
        guard let rec = recognizer, rec.isAvailable else { return onFail("Speech recognition isn't available for your language.") }
        let input = engine.inputNode, hw = input.outputFormat(forBus: 0)
        guard hw.sampleRate > 0 else { return onFail("No microphone found.") }
        // Tap must keep the hardware sample rate; only downmix to mono.
        let fmt = hw.channelCount > 1 ? AVAudioFormat(commonFormat: .pcmFormatFloat32, sampleRate: hw.sampleRate, channels: 1, interleaved: false) : hw
        input.removeTap(onBus: 0)
        input.installTap(onBus: 0, bufferSize: 2048, format: fmt) { [weak self] buf, _ in
            guard let self else { return }
            self.lock.lock(); let r = self.request; self.lock.unlock()
            r?.append(buf)
        }
        do { engine.prepare(); try engine.start() } catch {
            input.removeTap(onBus: 0)
            return onFail("Couldn't start the microphone: \(error.localizedDescription)")
        }
        running = true; quickFails = 0
        newTask()
    }

    private func newTask() {
        guard running, let rec = recognizer else { return }
        let r = SFSpeechAudioBufferRecognitionRequest()
        r.shouldReportPartialResults = true
        if rec.supportsOnDeviceRecognition { r.requiresOnDeviceRecognition = true }   // private, no server time cap
        lock.lock(); request = r; lock.unlock()
        started = Date()
        task = rec.recognitionTask(with: r) { [weak self] result, error in
            DispatchQueue.main.async {
                guard let self, self.running, self.request === r else { return }
                if let result { self.onWords(result.bestTranscription.segments.map(\.substring)) }
                guard error != nil || result?.isFinal == true else { return }
                // Sessions end on their own (silence, ~1 min limits): roll over to a fresh one.
                self.quickFails = Date().timeIntervalSince(self.started) < 1 ? self.quickFails + 1 : 0
                guard self.quickFails < 5 else {
                    self.stop()
                    return self.onFail("Speech recognition stopped: \(error?.localizedDescription ?? "unknown error")")
                }
                r.endAudio()
                DispatchQueue.main.asyncAfter(deadline: .now() + 0.2) { self.newTask() }
            }
        }
    }

    func stop() {
        running = false
        engine.stop()
        engine.inputNode.removeTap(onBus: 0)
        lock.lock(); request?.endAudio(); request = nil; lock.unlock()
        task?.cancel(); task = nil
    }
}
