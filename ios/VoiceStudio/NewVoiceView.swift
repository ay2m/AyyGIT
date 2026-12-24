import SwiftUI

struct NewVoiceView: View {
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

    private var canSave: Bool {
        !name.trimmingCharacters(in: .whitespaces).isEmpty
            && recorder.recording != nil && recorder.seconds >= Self.minimumSeconds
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
                    if let recording = recorder.recording {
                        Button("Play recording", systemImage: "play.circle") {
                            do { try player.play(recording) } catch { saveError = error.localizedDescription }
                        }
                    }
                } footer: {
                    if recorder.recording != nil, recorder.seconds < Self.minimumSeconds {
                        Text("Too short. Record at least 3 seconds.").foregroundStyle(.red)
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
                if recording { saveError = nil }
            }
            .onDisappear { recorder.discard() }
        }
    }

    private func save() async {
        guard let client = model.client, let audio = recorder.recording else { return }
        isSaving = true
        defer { isSaving = false }
        do {
            try await client.createVoice(name: name.trimmingCharacters(in: .whitespaces),
                                         language: language.rawValue, audio: audio)
            await model.refresh()
            dismiss()
        } catch {
            saveError = error.localizedDescription
        }
    }
}
