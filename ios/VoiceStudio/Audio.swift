import AVFoundation
import Observation

/// Records mono WAV, which every VoiceStudio engine accepts.
@MainActor @Observable
final class Recorder {
    private(set) var isRecording = false
    private(set) var seconds: TimeInterval = 0
    private(set) var recording: Data?
    var errorMessage: String?

    /// True while any screen is recording, so playback doesn't cut it off.
    static private(set) var isMicrophoneInUse = false

    private var recorder: AVAudioRecorder?
    private var ticker: Task<Void, Never>?
    private let url = URL.temporaryDirectory.appending(path: "\(UUID().uuidString).wav")

    func toggle() async {
        if isRecording { stop() } else { await start() }
    }

    private func start() async {
        errorMessage = nil
        guard await AVAudioApplication.requestRecordPermission() else {
            errorMessage = String(localized: "Microphone access is off. Turn it on in Settings.")
            return
        }
        do {
            let session = AVAudioSession.sharedInstance()
            try session.setCategory(.playAndRecord, options: .defaultToSpeaker)
            try session.setActive(true)
            let recorder = try AVAudioRecorder(url: url, settings: [
                AVFormatIDKey: kAudioFormatLinearPCM,
                AVSampleRateKey: 24_000,
                AVNumberOfChannelsKey: 1,
                AVLinearPCMBitDepthKey: 16,
                AVLinearPCMIsFloatKey: false,
                AVLinearPCMIsBigEndianKey: false,
            ])
            guard recorder.record() else {
                errorMessage = String(localized: "Recording couldn't start.")
                return
            }
            self.recorder = recorder
            recording = nil
            seconds = 0
            isRecording = true
            Self.isMicrophoneInUse = true
            ticker = Task { [weak self] in
                while !Task.isCancelled {
                    try? await Task.sleep(for: .milliseconds(200))
                    guard let self, let current = self.recorder else { continue }
                    // A call or Siri pauses the recorder behind our back: keep what we have.
                    guard current.isRecording else { return self.stop() }
                    self.seconds = current.currentTime
                }
            }
        } catch {
            errorMessage = error.localizedDescription
        }
    }

    func stop() {
        guard isRecording else { return }
        ticker?.cancel()
        seconds = max(seconds, recorder?.currentTime ?? 0)
        recorder?.stop()
        recorder = nil
        isRecording = false
        Self.isMicrophoneInUse = false
        AVAudioSession.release()
        recording = try? Data(contentsOf: url)
    }

    func discard() {
        stop()
        recording = nil
        seconds = 0
        try? FileManager.default.removeItem(at: url)
    }
}

@MainActor
final class Player: NSObject, AVAudioPlayerDelegate {
    private var player: AVAudioPlayer?

    func play(_ data: Data) throws {
        guard !Recorder.isMicrophoneInUse else { return }
        try AVAudioSession.sharedInstance().setCategory(.playback)
        try AVAudioSession.sharedInstance().setActive(true)
        player = try AVAudioPlayer(data: data)
        player?.delegate = self
        player?.play()
    }

    nonisolated func audioPlayerDidFinishPlaying(_ player: AVAudioPlayer, successfully flag: Bool) {
        Task { @MainActor in
            if !Recorder.isMicrophoneInUse { AVAudioSession.release() }
        }
    }
}

private extension AVAudioSession {
    /// Lets music or a podcast that we interrupted carry on.
    static func release() {
        try? sharedInstance().setActive(false, options: .notifyOthersOnDeactivation)
    }
}
