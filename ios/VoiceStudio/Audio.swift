import AVFoundation
import Observation

/// Records mono WAV, which every VoiceStudio engine accepts.
@MainActor @Observable
final class Recorder {
    private(set) var isRecording = false
    private(set) var seconds: TimeInterval = 0
    private(set) var recording: Data?
    private(set) var level: Float = 0
    private(set) var samples: [Float] = []
    var errorMessage: String?

    /// True while any screen is recording, so playback doesn't cut it off.
    static private(set) var isMicrophoneInUse = false

    private static let maxSamples = 28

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
            #if !os(macOS)
            let session = AVAudioSession.sharedInstance()
            try session.setCategory(.playAndRecord, options: .defaultToSpeaker)
            try session.setActive(true)
            #endif
            let recorder = try AVAudioRecorder(url: url, settings: [
                AVFormatIDKey: kAudioFormatLinearPCM,
                AVSampleRateKey: 24_000,
                AVNumberOfChannelsKey: 1,
                AVLinearPCMBitDepthKey: 16,
                AVLinearPCMIsFloatKey: false,
                AVLinearPCMIsBigEndianKey: false,
            ])
            recorder.isMeteringEnabled = true
            guard recorder.record() else {
                errorMessage = String(localized: "Recording couldn't start.")
                return
            }
            self.recorder = recorder
            recording = nil
            seconds = 0
            level = 0
            samples = []
            isRecording = true
            Self.isMicrophoneInUse = true
            ticker = Task { [weak self] in
                while !Task.isCancelled {
                    try? await Task.sleep(for: .milliseconds(60))
                    guard let self, let current = self.recorder else { continue }
                    // A call or Siri pauses the recorder behind our back: keep what we have.
                    guard current.isRecording else { return self.stop() }
                    current.updateMeters()
                    let db = current.averagePower(forChannel: 0)
                    let normalized = Self.normalizedPower(from: db)
                    self.seconds = current.currentTime
                    self.level = normalized
                    self.samples.append(normalized)
                    if self.samples.count > Self.maxSamples {
                        self.samples.removeFirst(self.samples.count - Self.maxSamples)
                    }
                }
            }
        } catch {
            errorMessage = error.localizedDescription
        }
    }

    func stop() {
        guard isRecording else { return }
        ticker?.cancel()
        ticker = nil
        seconds = max(seconds, recorder?.currentTime ?? 0)
        recorder?.stop()
        recorder = nil
        isRecording = false
        level = 0
        samples = []
        Self.isMicrophoneInUse = false
        AudioSessionControl.release()
        recording = try? Data(contentsOf: url)
    }

    func discard() {
        stop()
        recording = nil
        seconds = 0
        try? FileManager.default.removeItem(at: url)
    }

    private static func normalizedPower(from decibels: Float) -> Float {
        guard decibels.isFinite else { return 0 }
        let floor: Float = -50
        let clamped = max(floor, min(0, decibels))
        return (clamped - floor) / -floor
    }
}

/// Observable audio player with play/pause, stop, seeking, and progress tracking.
@MainActor @Observable
final class Player {
    private(set) var playingID: String?
    private(set) var isPlaying = false
    private(set) var currentTime: TimeInterval = 0
    private(set) var duration: TimeInterval = 0

    var progress: Double {
        duration > 0 ? min(max(currentTime / duration, 0), 1) : 0
    }

    private var audioPlayer: AVAudioPlayer?
    private var delegateProxy: DelegateProxy?
    private var ticker: Task<Void, Never>?

    func isActive(id: String) -> Bool {
        playingID == id
    }

    func isPlaying(id: String) -> Bool {
        playingID == id && isPlaying
    }

    func play(_ data: Data, id: String = UUID().uuidString) throws {
        guard !Recorder.isMicrophoneInUse else { return }
        stop(releaseSession: false)
        try AudioSessionControl.activatePlayback()
        let player = try AVAudioPlayer(data: data)
        let proxy = DelegateProxy { [weak self] in
            Task { @MainActor [weak self] in
                self?.handleFinished()
            }
        }
        player.delegate = proxy
        player.prepareToPlay()
        guard player.play() else { return }

        audioPlayer = player
        delegateProxy = proxy
        playingID = id
        duration = player.duration
        currentTime = 0
        isPlaying = true
        startTicker()
    }

    func togglePlayPause() {
        guard let audioPlayer else { return }
        if isPlaying {
            audioPlayer.pause()
            currentTime = audioPlayer.currentTime
            isPlaying = false
            ticker?.cancel()
            ticker = nil
        } else {
            guard !Recorder.isMicrophoneInUse else { return }
            try? AudioSessionControl.activatePlayback()
            if audioPlayer.play() {
                isPlaying = true
                startTicker()
            }
        }
    }

    func seek(to time: TimeInterval) {
        guard let audioPlayer else { return }
        let clamped = min(max(time, 0), duration)
        audioPlayer.currentTime = clamped
        currentTime = clamped
    }

    func stop() {
        stop(releaseSession: true)
    }

    private func stop(releaseSession: Bool) {
        ticker?.cancel()
        ticker = nil
        audioPlayer?.stop()
        audioPlayer = nil
        delegateProxy = nil
        playingID = nil
        isPlaying = false
        currentTime = 0
        duration = 0
        if releaseSession, !Recorder.isMicrophoneInUse {
            AudioSessionControl.release()
        }
    }

    private func startTicker() {
        ticker?.cancel()
        ticker = Task { [weak self] in
            while !Task.isCancelled {
                try? await Task.sleep(for: .milliseconds(60))
                guard let self, let player = self.audioPlayer else { return }
                self.currentTime = player.currentTime
                if !player.isPlaying, self.isPlaying {
                    self.handleFinished()
                    return
                }
            }
        }
    }

    private func handleFinished() {
        ticker?.cancel()
        ticker = nil
        audioPlayer = nil
        delegateProxy = nil
        playingID = nil
        isPlaying = false
        currentTime = 0
        duration = 0
        if !Recorder.isMicrophoneInUse {
            AudioSessionControl.release()
        }
    }
}

private final class DelegateProxy: NSObject, AVAudioPlayerDelegate, Sendable {
    private let onFinish: @Sendable () -> Void

    init(onFinish: @escaping @Sendable () -> Void) {
        self.onFinish = onFinish
    }

    func audioPlayerDidFinishPlaying(_ player: AVAudioPlayer, successfully flag: Bool) {
        onFinish()
    }
}

private enum AudioSessionControl {
    static func activatePlayback() throws {
        #if !os(macOS)
        try AVAudioSession.sharedInstance().setCategory(.playback)
        try AVAudioSession.sharedInstance().setActive(true)
        #endif
    }

    /// Lets music or a podcast that we interrupted carry on.
    static func release() {
        #if !os(macOS)
        try? AVAudioSession.sharedInstance().setActive(false, options: .notifyOthersOnDeactivation)
        #endif
    }
}
