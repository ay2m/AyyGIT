import AVFoundation
import SwiftUI
import UniformTypeIdentifiers

struct NewVoiceView: View {
    private struct Clip {
        let data: Data
        let fileExtension: String
        let seconds: TimeInterval
        var fileName: String?
    }

    /// Far more than a reference clip needs; stops a whole album being loaded into memory.
    private static let maximumBytes = 25_000_000

    /// Shorter clips give the engine too little to copy.
    private static let minimumSeconds: TimeInterval = 3

    @Environment(AppModel.self) private var model
    @Environment(\.dismiss) private var dismiss
    @State private var recorder = Recorder()
    @State private var player = Player()
    @State private var name = ""
    @State private var language = SpeechLanguage.arabic
    @State private var hasPermission = false
    @State private var isSaving = false
    @State private var saveError: String?
    @State private var imported: Clip?
    @State private var importing = false

    /// The imported file if there is one, otherwise what was just recorded.
    private var clip: Clip? {
        imported ?? recorder.recording.map { Clip(data: $0, fileExtension: "wav", seconds: recorder.seconds) }
    }

    private var canSave: Bool {
        !name.trimmingCharacters(in: .whitespaces).isEmpty
            && (clip?.seconds ?? 0) >= Self.minimumSeconds && !recorder.isRecording
            && hasPermission && !isSaving
    }

    var body: some View {
        NavigationStack {
            Form {
                Section {
                    TextField("Name", text: $name)
                    Picker("Language", selection: $language) {
                        ForEach(SpeechLanguage.allCases) { Text($0.title).tag($0) }
                    }
                }
                Section {
                    RecordButton(recorder: recorder)
                    Button("Choose an audio file", systemImage: "folder") { importing = true }
                        .disabled(recorder.isRecording)
                    if let fileName = imported?.fileName { Text(fileName).foregroundStyle(.secondary) }
                    if let clip {
                        Button("Play recording", systemImage: "play.circle") {
                            do { try player.play(clip.data) } catch { saveError = error.localizedDescription }
                        }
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
            .navigationBarTitleDisplayMode(.inline)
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
            .interactiveDismissDisabled(isSaving)
            .onChange(of: recorder.isRecording) { _, recording in
                if recording {
                    saveError = nil
                    imported = nil
                }
            }
            .onDisappear { recorder.discard() }
            .fileImporter(isPresented: $importing, allowedContentTypes: [.audio]) { load($0) }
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
        isSaving = true
        defer { isSaving = false }
        do {
            try await client.createVoice(name: name.trimmingCharacters(in: .whitespaces),
                                         language: language.rawValue, audio: clip.data,
                                         fileExtension: clip.fileExtension)
            await model.refresh()
            dismiss()
        } catch {
            saveError = error.localizedDescription
        }
    }
}
