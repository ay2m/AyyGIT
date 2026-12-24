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

/// Blends multiple audio clips with custom weights into a normalized 24 kHz mono WAV.
enum AudioBlender {
    enum BlendError: LocalizedError {
        case emptyInput
        case unsupportedFormat

        var errorDescription: String? {
            switch self {
            case .emptyInput: String(localized: "Select at least two voices to merge.")
            case .unsupportedFormat: String(localized: "One of the voice clips couldn't be blended.")
            }
        }
    }

    static func blendWAV(clips: [(Data, Double)], sampleRate: Double = 24_000) throws -> Data {
        guard clips.count >= 2 else { throw BlendError.emptyInput }
        let totalWeight = clips.reduce(0.0) { $0 + max($1.1, 0) }
        let normWeights = clips.map { totalWeight > 0 ? max($0.1, 0) / totalWeight : 1.0 / Double(clips.count) }

        var decoded: [[Float]] = []
        var maxLength = 0

        for (data, _) in clips {
            let samples = try decodeToMonoFloat(data: data, sampleRate: sampleRate)
            maxLength = max(maxLength, samples.count)
            decoded.append(samples)
        }

        guard maxLength > 0 else { throw BlendError.unsupportedFormat }

        var mixed = [Float](repeating: 0, count: maxLength)
        for (index, samples) in decoded.enumerated() {
            let weight = Float(normWeights[index])
            for i in 0..<samples.count {
                mixed[i] += samples[i] * weight
            }
        }

        // Peak-normalize to 0.95 to avoid clipping.
        let peak = mixed.reduce(Float(0)) { max($0, abs($1)) }
        if peak > 0.0001 {
            let gain = min(0.95 / peak, 2.0)
            for i in mixed.indices {
                mixed[i] = max(-1, min(1, mixed[i] * gain))
            }
        }

        return encodePCM16WAV(samples: mixed, sampleRate: Int(sampleRate))
    }

    private static func decodeToMonoFloat(data: Data, sampleRate: Double) throws -> [Float] {
        let tempURL = URL.temporaryDirectory.appending(path: "blend-\(UUID().uuidString).wav")
        try data.write(to: tempURL, options: .atomic)
        defer { try? FileManager.default.removeItem(at: tempURL) }

        let file = try AVAudioFile(forReading: tempURL)
        let sourceFormat = file.processingFormat
        let frameCount = AVAudioFrameCount(file.length)
        guard frameCount > 0,
              let inputBuffer = AVAudioPCMBuffer(pcmFormat: sourceFormat, frameCapacity: frameCount)
        else { throw BlendError.unsupportedFormat }
        try file.read(into: inputBuffer)

        guard let targetFormat = AVAudioFormat(
            commonFormat: .pcmFormatFloat32,
            sampleRate: sampleRate,
            channels: 1,
            interleaved: false
        ) else { throw BlendError.unsupportedFormat }

        if sourceFormat.sampleRate == sampleRate, sourceFormat.channelCount == 1,
           sourceFormat.commonFormat == .pcmFormatFloat32,
           let channel = inputBuffer.floatChannelData?[0] {
            return Array(UnsafeBufferPointer(start: channel, count: Int(inputBuffer.frameLength)))
        }

        guard let converter = AVAudioConverter(from: sourceFormat, to: targetFormat) else {
            throw BlendError.unsupportedFormat
        }
        let ratio = sampleRate / sourceFormat.sampleRate
        let outputCapacity = AVAudioFrameCount(Double(inputBuffer.frameLength) * ratio) + 1024
        guard let outputBuffer = AVAudioPCMBuffer(pcmFormat: targetFormat, frameCapacity: outputCapacity) else {
            throw BlendError.unsupportedFormat
        }

        var consumed = false
        var conversionError: NSError?
        converter.convert(to: outputBuffer, error: &conversionError) { _, outStatus in
            if consumed {
                outStatus.pointee = .endOfStream
                return nil
            }
            consumed = true
            outStatus.pointee = .haveData
            return inputBuffer
        }

        if let conversionError { throw conversionError }
        guard let channel = outputBuffer.floatChannelData?[0], outputBuffer.frameLength > 0 else {
            throw BlendError.unsupportedFormat
        }
        return Array(UnsafeBufferPointer(start: channel, count: Int(outputBuffer.frameLength)))
    }

    /// Writes a standard 16-bit PCM mono WAV header + sample payload.
    static func encodePCM16WAV(samples: [Float], sampleRate: Int) -> Data {
        let numChannels: UInt16 = 1
        let bitsPerSample: UInt16 = 16
        let byteRate = UInt32(sampleRate) * UInt32(numChannels) * UInt32(bitsPerSample / 8)
        let blockAlign = numChannels * (bitsPerSample / 8)
        let dataSize = UInt32(samples.count * 2)
        let chunkSize = 36 + dataSize

        var out = Data(capacity: Int(44 + dataSize))
        out.append(contentsOf: "RIFF".utf8)
        out.append(littleEndian: chunkSize)
        out.append(contentsOf: "WAVE".utf8)
        out.append(contentsOf: "fmt ".utf8)
        out.append(littleEndian: UInt32(16))
        out.append(littleEndian: UInt16(1))
        out.append(littleEndian: numChannels)
        out.append(littleEndian: UInt32(sampleRate))
        out.append(littleEndian: byteRate)
        out.append(littleEndian: blockAlign)
        out.append(littleEndian: bitsPerSample)
        out.append(contentsOf: "data".utf8)
        out.append(littleEndian: dataSize)

        for sample in samples {
            let clamped = max(-1.0, min(1.0, sample))
            let int16 = Int16(clamped * Float(Int16.max))
            out.append(littleEndian: int16)
        }
        return out
    }
}

private extension Data {
    mutating func append<T: FixedWidthInteger>(littleEndian value: T) {
        var le = value.littleEndian
        Swift.withUnsafeBytes(of: &le) { append(contentsOf: $0) }
    }
}
