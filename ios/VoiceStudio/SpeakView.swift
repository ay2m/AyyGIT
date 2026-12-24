import SwiftUI
import UniformTypeIdentifiers

struct SpeakView: View {
    private static let speedPresets: [Double] = [0.75, 1.0, 1.25, 1.5]
    private static let playerID = "speak:latest"

    @Environment(AppModel.self) private var model
    @State private var isGenerating = false
    @State private var generationTask: Task<Void, Never>?
    @State private var generationStart: Date?
    @State private var errorMessage: String?
    @State private var audio: Data?
    @State private var file: URL?
    @State private var exportingFile = false
    @FocusState private var editing: Bool

    /// The chosen voice if it still exists, otherwise the first one.
    private var selectedVoice: Voice? {
        model.voices.first { $0.id == model.draftVoiceID } ?? model.voices.first
    }

    private var trimmedText: String {
        model.draftText.trimmingCharacters(in: .whitespacesAndNewlines)
    }

    private var wordCount: Int {
        trimmedText.split(whereSeparator: \.isWhitespace).count
    }

    private var canGenerate: Bool {
        !isGenerating && selectedVoice != nil && !trimmedText.isEmpty
    }

    private var suggestedFilename: String {
        let voicePart = selectedVoice?.name.trimmingCharacters(in: .whitespacesAndNewlines)
        let prefix = (voicePart?.isEmpty == false ? voicePart! : "VoiceStudio")
            .replacingOccurrences(of: "/", with: "-")
        return "\(prefix).wav"
    }

    var body: some View {
        @Bindable var model = model
        NavigationStack {
            Form {
                Section {
                    TextField("Type what the voice should say", text: $model.draftText, axis: .vertical)
                        .lineLimit(4...10)
                        .focused($editing)

                    HStack(spacing: 16) {
                        Button("Paste", systemImage: "doc.on.clipboard") {
                            if let pasted = Clipboard.string {
                                model.draftText = pasted
                            }
                        }
                        .buttonStyle(.borderless)
                        .font(.subheadline)

                        if !model.draftText.isEmpty {
                            Button("Clear", systemImage: "xmark.circle") {
                                model.draftText = ""
                            }
                            .buttonStyle(.borderless)
                            .font(.subheadline)
                            .foregroundStyle(.secondary)
                        }

                        Spacer()

                        if wordCount > 0 {
                            Text("\(wordCount) words")
                                .font(.caption)
                                .foregroundStyle(.secondary)
                                .monospacedDigit()
                        }
                    }
                } header: {
                    Text("Text")
                }

                Section {
                    Picker("Voice", selection: Binding(get: { selectedVoice?.id }, set: { model.draftVoiceID = $0 })) {
                        if model.voices.isEmpty { Text("No voices yet").tag(String?.none) }
                        ForEach(model.voices) { voice in
                            Text(voice.name).tag(Optional(voice.id))
                        }
                    }
                    Picker("Language", selection: $model.draftLanguage) {
                        ForEach(SpeechLanguage.allCases) { Text($0.title).tag($0) }
                    }
                    VStack(alignment: .leading, spacing: 10) {
                        LabeledContent("Speed") {
                            Text(model.draftSpeed, format: .number.precision(.fractionLength(2))) + Text(verbatim: "×")
                        }
                        Slider(value: $model.draftSpeed, in: 0.5...2.0, step: 0.05) { Text("Speed") }
                        HStack(spacing: 8) {
                            ForEach(Self.speedPresets, id: \.self) { preset in
                                let selected = abs(model.draftSpeed - preset) < 0.01
                                Button {
                                    model.draftSpeed = preset
                                } label: {
                                    Text(preset, format: .number.precision(.fractionLength(preset == 1.0 || preset == 1.5 ? 1 : 2)))
                                        + Text(verbatim: "×")
                                }
                                .buttonStyle(.bordered)
                                .controlSize(.small)
                                .tint(selected ? .accentColor : .secondary)
                                .frame(maxWidth: .infinity)
                            }
                        }
                    }
                }

                Section {
                    if isGenerating {
                        HStack {
                            ProgressView()
                            if let start = generationStart {
                                TimelineView(.periodic(from: start, by: 1)) { context in
                                    let elapsed = max(0, context.date.timeIntervalSince(start))
                                    Text("Generating… \(Duration.seconds(elapsed).formatted(.time(pattern: .minuteSecond)))")
                                        .foregroundStyle(.secondary)
                                        .monospacedDigit()
                                }
                            } else {
                                Text("Generating…")
                                    .foregroundStyle(.secondary)
                            }
                            Spacer()
                            Button("Cancel", role: .destructive) {
                                cancelGeneration()
                            }
                            .buttonStyle(.borderless)
                        }
                    } else {
                        Button {
                            startGeneration()
                        } label: {
                            Label("Generate", systemImage: "waveform")
                        }
                        .disabled(!canGenerate)
                    }

                    ErrorText(message: errorMessage)
                }

                if let audio, let file {
                    Section("Result") {
                        AudioPlayerBar(id: Self.playerID, data: audio, player: model.player) { message in
                            errorMessage = message
                        }
                        ShareLink("Share", item: file)
                        Button("Save to Files", systemImage: "square.and.arrow.down") {
                            exportingFile = true
                        }
                    }
                }
            }
            .navigationTitle("Speak")
            .toolbar {
                #if os(iOS)
                ToolbarItemGroup(placement: .keyboard) {
                    Spacer()
                    Button("Done") { editing = false }
                }
                #endif
            }
            .fileExporter(
                isPresented: $exportingFile,
                document: audio.map { WAVDocument(data: $0) },
                contentType: .wav,
                defaultFilename: suggestedFilename
            ) { result in
                if case .failure(let error) = result {
                    errorMessage = error.localizedDescription
                }
            }
        }
    }

    private func startGeneration() {
        generationTask?.cancel()
        generationTask = Task { await generate() }
    }

    private func cancelGeneration() {
        generationTask?.cancel()
        generationTask = nil
        isGenerating = false
        generationStart = nil
    }

    private func generate() async {
        guard let client = model.client, let voice = selectedVoice else { return }
        editing = false
        isGenerating = true
        generationStart = Date()
        errorMessage = nil
        defer {
            isGenerating = false
            generationStart = nil
            generationTask = nil
        }
        do {
            let result = try await client.generate(
                text: model.draftText,
                voiceID: voice.id,
                language: model.draftLanguage.rawValue,
                speed: model.draftSpeed
            )
            try Task.checkCancellation()
            let url = URL.temporaryDirectory.appending(path: suggestedFilename)
            try result.write(to: url, options: .atomic)
            audio = result
            file = url
            errorMessage = nil
            model.noteTakeGenerated()
            try model.player.play(result, id: Self.playerID)
        } catch is CancellationError {
            // User cancelled intentionally.
        } catch {
            errorMessage = error.localizedDescription
        }
    }
}
