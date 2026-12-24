import AVFoundation
import SwiftUI
import UniformTypeIdentifiers

struct NewVoiceView: View {
    private struct Clip {
        let data: Data
        let fileExtension: String
        let seconds: TimeInterval
        var fileName: String?
        var isCleaned = false
    }

    /// Far more than a reference clip needs; stops a whole album being loaded into memory.
    private static let maximumBytes = 25_000_000

    /// Shorter clips give the engine too little to copy.
    private static let minimumSeconds: TimeInterval = 3
    private static let idealMinimumSeconds: TimeInterval = 5
    private static let idealMaximumSeconds: TimeInterval = 15
    private static let playerID = "newvoice:preview"

    @Environment(AppModel.self) private var model
    @Environment(\.dismiss) private var dismiss
    @State private var recorder = Recorder()
    @State private var name = ""
    @State private var description = ""
    @State private var language = SpeechLanguage.arabic
    @State private var hasPermission = false
    @State private var isSaving = false
    @State private var isCleaning = false
    @State private var saveError: String?
    @State private var imported: Clip?
    @State private var importing = false

    /// The imported or cleaned clip if there is one, otherwise what was just recorded.
    private var clip: Clip? {
        imported ?? recorder.recording.map { Clip(data: $0, fileExtension: "wav", seconds: recorder.seconds) }
    }

    private var activeSeconds: TimeInterval {
        recorder.isRecording ? recorder.seconds : (clip?.seconds ?? 0)
    }

    private var durationColor: Color {
        if activeSeconds < Self.minimumSeconds { return .orange }
        if activeSeconds <= Self.idealMaximumSeconds { return .green }
        return .accentColor
    }

    private var canSave: Bool {
        !name.trimmingCharacters(in: .whitespaces).isEmpty
            && (clip?.seconds ?? 0) >= Self.minimumSeconds && !recorder.isRecording
            && hasPermission && !isSaving && !isCleaning
    }

    var body: some View {
        NavigationStack {
            Form {
                Section {
                    TextField("Name", text: $name)
                    if model.backend == .integrated {
                        TextField("Description (optional)", text: $description)
                    }
                    Picker("Language", selection: $language) {
                        ForEach(SpeechLanguage.allCases) { Text($0.title).tag($0) }
                    }
                }

                Section {
                    VStack(alignment: .leading, spacing: 6) {
                        Label("Sample script", systemImage: "text.quote")
                            .font(.caption)
                            .foregroundStyle(.secondary)
                        Text(language.samplePrompt)
                            .font(.callout)
                            .foregroundStyle(.primary)
                    }
                    .padding(.vertical, 2)
                }

                Section {
                    RecordButton(recorder: recorder)
                        .disabled(isCleaning)

                    if activeSeconds > 0 {
                        VStack(alignment: .leading, spacing: 4) {
                            ProgressView(value: min(activeSeconds, Self.idealMaximumSeconds), total: Self.idealMaximumSeconds)
                                .tint(durationColor)
                            HStack {
                                Text(durationHint)
                                    .font(.caption)
                                    .foregroundStyle(activeSeconds < Self.minimumSeconds && !recorder.isRecording ? .red : .secondary)
                                Spacer()
                                Text(Duration.seconds(activeSeconds).formatted(.time(pattern: .minuteSecond)))
                                    .font(.caption)
                                    .monospacedDigit()
                                    .foregroundStyle(.secondary)
                            }
                        }
                    }

                    Button("Choose an audio file", systemImage: "folder") { importing = true }
                        .disabled(recorder.isRecording || isCleaning)
                    if let fileName = imported?.fileName {
                        Text(fileName).foregroundStyle(.secondary)
                    }
                    if let clip, !recorder.isRecording {
                        AudioPlayerBar(
                            id: Self.playerID,
                            data: clip.data,
                            player: model.player,
                            durationHint: clip.seconds
                        ) { message in
                            saveError = message
                        }

                        if model.backend == .voiceStudio {
                            Button {
                                Task { await cleanCurrentClip(clip) }
                            } label: {
                                if isCleaning {
                                    HStack {
                                        ProgressView()
                                        Text("Cleaning vocals…")
                                            .foregroundStyle(.secondary)
                                    }
                                } else if clip.isCleaned {
                                    Label("Vocals cleaned", systemImage: "checkmark.circle.fill")
                                        .foregroundStyle(.green)
                                } else {
                                    Label("Clean audio with AI", systemImage: "sparkles")
                                }
                            }
                            .disabled(isCleaning || clip.isCleaned || !model.canManage)
                        }

                        Button("Discard clip", systemImage: "trash", role: .destructive) {
                            discardClip()
                        }
                        .disabled(isCleaning)
                    }
                } footer: {
                    if let clip, clip.seconds < Self.minimumSeconds, !recorder.isRecording {
                        Text("Too short. Use at least 3 seconds.").foregroundStyle(.red)
                    } else {
                        Text("Read a few sentences in a quiet room. 5 to 15 seconds works best.")
                    }
                }

                Section {
                    Toggle("This is my voice, or I have the speaker's permission", isOn: $hasPermission)
                    ErrorText(message: saveError ?? recorder.errorMessage)
                }
            }
            .navigationTitle("New voice")
            .inlineNavigationTitle()
            .toolbar {
                ToolbarItem(placement: .cancellationAction) {
                    Button("Cancel") { dismiss() }
                }
                ToolbarItem(placement: .confirmationAction) {
                    if isSaving {
                        ProgressView()
                    } else {
                        Button("Save") { Task { await save() } }.disabled(!canSave)
                    }
                }
            }
            .interactiveDismissDisabled(isSaving || isCleaning)
            .onChange(of: recorder.isRecording) { _, recording in
                if recording {
                    saveError = nil
                    imported = nil
                    if model.player.isActive(id: Self.playerID) { model.player.stop() }
                }
            }
            .onDisappear {
                if model.player.isActive(id: Self.playerID) { model.player.stop() }
                recorder.discard()
            }
            .fileImporter(isPresented: $importing, allowedContentTypes: [.audio]) { load($0) }
        }
    }

    private var durationHint: String {
        if activeSeconds < Self.minimumSeconds {
            return String(localized: "Keep going — at least 3 seconds needed")
        }
        if activeSeconds < Self.idealMinimumSeconds {
            return String(localized: "Usable — 5 to 15 seconds works best")
        }
        if activeSeconds <= Self.idealMaximumSeconds {
            return String(localized: "Great length for voice cloning")
        }
        return String(localized: "Ready to save")
    }

    private func discardClip() {
        if model.player.isActive(id: Self.playerID) { model.player.stop() }
        imported = nil
        recorder.discard()
        saveError = nil
    }

    private func cleanCurrentClip(_ clip: Clip) async {
        guard let client = model.client else { return }
        if model.player.isActive(id: Self.playerID) { model.player.stop() }
        isCleaning = true
        defer { isCleaning = false }
        do {
            let cleaned = try await client.cleanAudio(audio: clip.data, fileExtension: clip.fileExtension)
            let seconds = (try? AVAudioPlayer(data: cleaned).duration) ?? clip.seconds
            imported = Clip(
                data: cleaned,
                fileExtension: "wav",
                seconds: seconds,
                fileName: clip.fileName,
                isCleaned: true
            )
            saveError = nil
        } catch {
            saveError = error.localizedDescription
        }
    }

    private func load(_ result: Result<URL, any Error>) {
        do {
            let url = try result.get()
            let scoped = url.startAccessingSecurityScopedResource()
            defer { if scoped { url.stopAccessingSecurityScopedResource() } }
            let size = try url.resourceValues(forKeys: [.fileSizeKey]).fileSize ?? 0
            guard size <= Self.maximumBytes else {
                saveError = String(localized: "That file is too large. Choose a short clip.")
                return
            }
            let data = try Data(contentsOf: url)
            let seconds = try AVAudioPlayer(data: data).duration
            imported = Clip(data: data, fileExtension: url.pathExtension, seconds: seconds, fileName: url.lastPathComponent)
            saveError = nil
        } catch {
            saveError = error.localizedDescription
        }
    }

    private func save() async {
        guard let client = model.client, let clip else { return }
        if model.player.isActive(id: Self.playerID) { model.player.stop() }
        isSaving = true
        defer { isSaving = false }
        do {
            try await client.createVoice(
                name: name.trimmingCharacters(in: .whitespaces),
                language: language.rawValue,
                audio: clip.data,
                fileExtension: clip.fileExtension,
                description: description.trimmingCharacters(in: .whitespacesAndNewlines)
            )
            await model.refresh()
            dismiss()
        } catch {
            saveError = error.localizedDescription
        }
    }
}
