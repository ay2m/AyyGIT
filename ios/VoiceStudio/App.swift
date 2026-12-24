import AVFoundation
import SwiftUI
import UniformTypeIdentifiers
#if canImport(UIKit)
import UIKit
#elseif canImport(AppKit)
import AppKit
#endif

/// Cross-platform clipboard helper for iOS, iPadOS, visionOS, and macOS.
enum Clipboard {
    static var string: String? {
        #if canImport(UIKit) && !os(tvOS)
        UIPasteboard.general.string
        #elseif canImport(AppKit)
        NSPasteboard.general.string(forType: .string)
        #else
        nil
        #endif
    }

    static func copy(_ text: String) {
        #if canImport(UIKit) && !os(tvOS)
        UIPasteboard.general.string = text
        #elseif canImport(AppKit)
        NSPasteboard.general.clearContents()
        NSPasteboard.general.setString(text, forType: .string)
        #endif
    }
}

extension View {
    @ViewBuilder
    func inlineNavigationTitle() -> some View {
        #if os(iOS)
        navigationBarTitleDisplayMode(.inline)
        #else
        self
        #endif
    }
}

@main
struct VoiceStudioApp: App {
    @State private var model = AppModel()

    var body: some Scene {
        WindowGroup {
            RootView()
                .environment(model)
        }
    }
}

struct RootView: View {
    @Environment(AppModel.self) private var model

    var body: some View {
        @Bindable var model = model
        if model.client == nil {
            ConnectView()
                .task { await model.autoConnect() }
        } else {
            TabView(selection: $model.selectedTab) {
                Tab("Voices", systemImage: "person.wave.2", value: AppTab.voices) { VoicesView() }
                Tab("Speak", systemImage: "text.bubble", value: AppTab.speak) { SpeakView() }
                Tab("History", systemImage: "clock", value: AppTab.history) { HistoryView() }
                Tab("Dictate", systemImage: "mic", value: AppTab.dictate) { DictateView() }
                Tab("Studio", systemImage: "wand.and.stars", value: AppTab.studio) { StudioView() }
            }
        }
    }
}

/// A red line of text for whatever just went wrong.
/// Explains why some actions are missing or greyed out.
struct ComputerOnlyNote: View {
    var body: some View {
        Text("Some actions are available only on the computer running the server.")
    }
}

struct ErrorText: View {
    let message: String?

    var body: some View {
        if let message {
            Label(message, systemImage: "exclamationmark.triangle")
                .foregroundStyle(.red)
                .font(.callout)
        }
    }
}

/// Record/Stop control with a live microphone level waveform while recording.
struct RecordButton: View {
    @Environment(AppModel.self) private var model
    let recorder: Recorder

    var body: some View {
        VStack(alignment: .leading, spacing: 10) {
            Button {
                model.player.stop()
                Task { await recorder.toggle() }
            } label: {
                HStack {
                    Label(recorder.isRecording ? "Stop recording" : "Record",
                          systemImage: recorder.isRecording ? "stop.circle.fill" : "record.circle")
                        .fontWeight(recorder.isRecording ? .semibold : .regular)
                    Spacer()
                    Text(Duration.seconds(recorder.seconds).formatted(.time(pattern: .minuteSecond)))
                        .monospacedDigit()
                        .foregroundStyle(recorder.isRecording ? .red : .secondary)
                }
            }
            .tint(recorder.isRecording ? .red : .accentColor)

            if recorder.isRecording {
                LiveWaveformView(samples: recorder.samples)
                    .frame(height: 28)
                    .transition(.opacity.combined(with: .scale(scale: 0.95)))
            }
        }
        .animation(.easeInOut(duration: 0.2), value: recorder.isRecording)
    }
}

/// Animated vertical bar waveform driven by live microphone levels.
struct LiveWaveformView: View {
    let samples: [Float]
    private let barCount = 28

    var body: some View {
        HStack(alignment: .center, spacing: 3) {
            ForEach(0..<barCount, id: \.self) { index in
                let offset = index - max(0, barCount - samples.count)
                let sample = offset >= 0 && offset < samples.count ? samples[offset] : 0.08
                Capsule()
                    .fill(Color.red.gradient)
                    .frame(maxWidth: .infinity)
                    .frame(height: max(4, CGFloat(sample) * 26))
            }
        }
        .animation(.linear(duration: 0.08), value: samples)
        .accessibilityHidden(true)
    }
}

/// Inline audio player with play/pause, scrubbing, and elapsed/total time.
struct AudioPlayerBar: View {
    let id: String
    let data: Data
    let player: Player
    var durationHint: TimeInterval?
    var onError: ((String) -> Void)?

    private var isActive: Bool { player.isActive(id: id) }
    private var isPlaying: Bool { player.isPlaying(id: id) }

    private var totalDuration: TimeInterval {
        if isActive, player.duration > 0 { return player.duration }
        if let durationHint, durationHint > 0 { return durationHint }
        return (try? AVAudioPlayer(data: data).duration) ?? 0
    }

    private var displayedTime: TimeInterval {
        isActive ? player.currentTime : 0
    }

    var body: some View {
        VStack(spacing: 6) {
            HStack(spacing: 12) {
                Button {
                    togglePlayback()
                } label: {
                    Image(systemName: isPlaying ? "pause.circle.fill" : "play.circle.fill")
                        .font(.title2)
                }
                .buttonStyle(.borderless)
                .accessibilityLabel(isPlaying ? String(localized: "Pause") : String(localized: "Play"))

                Slider(
                    value: Binding(
                        get: { displayedTime },
                        set: { newValue in
                            if !isActive {
                                startPlayback()
                            }
                            player.seek(to: newValue)
                        }
                    ),
                    in: 0...max(totalDuration, 0.1)
                )

                if isActive {
                    Button {
                        player.stop()
                    } label: {
                        Image(systemName: "stop.fill")
                            .font(.caption)
                            .foregroundStyle(.secondary)
                    }
                    .buttonStyle(.borderless)
                    .accessibilityLabel(String(localized: "Stop"))
                }
            }

            HStack {
                Text(Duration.seconds(displayedTime).formatted(.time(pattern: .minuteSecond)))
                Spacer()
                Text(Duration.seconds(totalDuration).formatted(.time(pattern: .minuteSecond)))
            }
            .font(.caption2)
            .monospacedDigit()
            .foregroundStyle(.secondary)
        }
        .padding(.vertical, 2)
    }

    private func togglePlayback() {
        if isActive {
            player.togglePlayPause()
        } else {
            startPlayback()
        }
    }

    private func startPlayback() {
        do {
            try player.play(data, id: id)
        } catch {
            onError?(error.localizedDescription)
        }
    }
}

/// Exportable WAV audio file for "Save to Files".
struct WAVDocument: FileDocument {
    static var readableContentTypes: [UTType] { [.wav] }

    let data: Data

    init(data: Data) {
        self.data = data
    }

    init(configuration: ReadConfiguration) throws {
        data = configuration.file.regularFileContents ?? Data()
    }

    func fileWrapper(configuration: WriteConfiguration) throws -> FileWrapper {
        FileWrapper(regularFileWithContents: data)
    }
}
