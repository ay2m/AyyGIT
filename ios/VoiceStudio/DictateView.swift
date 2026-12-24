import SwiftUI
import UniformTypeIdentifiers

struct DictateView: View {
    private struct AudioSource {
        let data: Data
        let fileExtension: String
        let fileName: String?
    }

    private static let maximumBytes = 25_000_000
    private static let playerID = "dictate:latest"

    @Environment(AppModel.self) private var model
    @State private var recorder = Recorder()
    @State private var language = SpeechLanguage.auto
    @State private var transcript = ""
    @State private var isTranscribing = false
    @State private var transcribeTask: Task<Void, Never>?
    @State private var errorMessage: String?
    @State private var lastAudio: AudioSource?
    @State private var importing = false
    @State private var copied = false
    @FocusState private var editing: Bool

    private var trimmedTranscript: String {
        transcript.trimmingCharacters(in: .whitespacesAndNewlines)
    }

    private var wordCount: Int {
        trimmedTranscript.split(whereSeparator: \.isWhitespace).count
    }

    var body: some View {
        NavigationStack {
            Form {
                Section {
                    if model.backend == .integrated {
                        Picker("Language", selection: $language) {
                            ForEach(SpeechLanguage.allCases) { Text($0.title).tag($0) }
                        }
                    }

                    RecordButton(recorder: recorder)
                        .disabled(isTranscribing)
                    Button("Choose an audio file", systemImage: "folder") {
                        importing = true
                    }
                    .disabled(recorder.isRecording || isTranscribing)

                    if let fileName = lastAudio?.fileName {
                        Text(fileName)
                            .font(.caption)
                            .foregroundStyle(.secondary)
                    }

                    if isTranscribing {
                        HStack {
                            ProgressView("Transcribing…")
                            Spacer()
                            Button("Cancel", role: .destructive) {
                                cancelTranscription()
                            }
                            .buttonStyle(.borderless)
                        }
                    }

                    if let lastAudio, !recorder.isRecording {
                        AudioPlayerBar(id: Self.playerID, data: lastAudio.data, player: model.player) { message in
                            errorMessage = message
                        }
                        if !isTranscribing {
                            Button("Transcribe again", systemImage: "arrow.clockwise") {
                                startTranscription(lastAudio)
                            }
                        }
                    }

                    ErrorText(message: errorMessage ?? recorder.errorMessage)
                }

                if !transcript.isEmpty {
                    Section {
                        TextField("Transcript", text: $transcript, axis: .vertical)
                            .lineLimit(3...12)
                            .focused($editing)

                        HStack(spacing: 16) {
                            Button(copied ? "Copied" : "Copy", systemImage: copied ? "checkmark" : "doc.on.doc") {
                                copyText(transcript)
                            }
                            .buttonStyle(.borderless)
                            .tint(copied ? .green : .accentColor)

                            Button("Clear", systemImage: "xmark.circle") {
                                transcript = ""
                            }
                            .buttonStyle(.borderless)
                            .foregroundStyle(.secondary)

                            Spacer()

                            if wordCount > 0 {
                                Text("\(wordCount) words")
                                    .font(.caption)
                                    .foregroundStyle(.secondary)
                                    .monospacedDigit()
                            }
                        }

                        Button("Speak this text", systemImage: "text.bubble") {
                            model.speak(text: trimmedTranscript)
                        }
                        .disabled(trimmedTranscript.isEmpty)

                        ShareLink("Share", item: transcript)
                    } header: {
                        Text("Text")
                    }
                }

                if !model.dictations.isEmpty {
                    Section {
                        ForEach(model.dictations) { entry in
                            Button {
                                transcript = entry.text
                            } label: {
                                VStack(alignment: .leading, spacing: 3) {
                                    Text(entry.text)
                                        .lineLimit(2)
                                        .foregroundStyle(Color.primary)
                                    Text(entry.createdAt, format: .relative(presentation: .named))
                                        .font(.caption)
                                        .foregroundStyle(.secondary)
                                }
                            }
                            .swipeActions(edge: .trailing) {
                                Button("Delete", systemImage: "trash", role: .destructive) {
                                    model.deleteDictation(id: entry.id)
                                }
                            }
                            .contextMenu {
                                Button("Copy", systemImage: "doc.on.doc") {
                                    copyText(entry.text)
                                }
                                Button("Speak this text", systemImage: "text.bubble") {
                                    model.speak(text: entry.text)
                                }
                                ShareLink("Share", item: entry.text)
                                Divider()
                                Button("Delete", systemImage: "trash", role: .destructive) {
                                    model.deleteDictation(id: entry.id)
                                }
                            }
                        }
                    } header: {
                        HStack {
                            Text("Recent")
                            Spacer()
                            Button("Clear all") {
                                model.clearDictations()
                            }
                            .font(.caption)
                            .textCase(nil)
                        }
                    }
                }
            }
            .navigationTitle("Dictate")
            .toolbar {
                #if os(iOS)
                ToolbarItemGroup(placement: .keyboard) {
                    Spacer()
                    Button("Done") { editing = false }
                }
                #endif
            }
            .onChange(of: recorder.recording) { _, audio in
                if let audio {
                    let source = AudioSource(data: audio, fileExtension: "wav", fileName: nil)
                    lastAudio = source
                    startTranscription(source)
                }
            }
            .onChange(of: recorder.isRecording) { _, recording in
                if recording {
                    errorMessage = nil
                    if model.player.isActive(id: Self.playerID) { model.player.stop() }
                }
            }
            .onDisappear { recorder.stop() }
            .fileImporter(isPresented: $importing, allowedContentTypes: [.audio]) { loadFile($0) }
        }
    }

    private func loadFile(_ result: Result<URL, any Error>) {
        do {
            let url = try result.get()
            let scoped = url.startAccessingSecurityScopedResource()
            defer { if scoped { url.stopAccessingSecurityScopedResource() } }
            let size = try url.resourceValues(forKeys: [.fileSizeKey]).fileSize ?? 0
            guard size <= Self.maximumBytes else {
                errorMessage = String(localized: "That file is too large. Choose a short clip.")
                return
            }
            let data = try Data(contentsOf: url)
            let source = AudioSource(data: data, fileExtension: url.pathExtension, fileName: url.lastPathComponent)
            lastAudio = source
            errorMessage = nil
            startTranscription(source)
        } catch {
            errorMessage = error.localizedDescription
        }
    }

    private func startTranscription(_ source: AudioSource) {
        transcribeTask?.cancel()
        transcribeTask = Task { await transcribe(source) }
    }

    private func cancelTranscription() {
        transcribeTask?.cancel()
        transcribeTask = nil
        isTranscribing = false
    }

    private func transcribe(_ source: AudioSource) async {
        guard let client = model.client else { return }
        isTranscribing = true
        errorMessage = nil
        defer {
            isTranscribing = false
            transcribeTask = nil
        }
        do {
            let result = try await client.transcribe(
                audio: source.data,
                fileExtension: source.fileExtension,
                language: language
            )
            try Task.checkCancellation()
            transcript = result
            model.recordDictation(result)
            errorMessage = nil
        } catch is CancellationError {
            // User cancelled intentionally.
        } catch {
            errorMessage = error.localizedDescription
        }
    }

    private func copyText(_ value: String) {
        Clipboard.copy(value)
        copied = true
        Task {
            try? await Task.sleep(for: .seconds(1.5))
            copied = false
        }
    }
}
