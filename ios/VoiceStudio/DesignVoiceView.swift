import SwiftUI

struct DesignVoiceView: View {
    @Environment(AppModel.self) private var model
    @Environment(\.dismiss) private var dismiss
    @State private var name = ""
    @State private var language = SpeechLanguage.auto
    @State private var design = VoiceDesign()
    @State private var isSaving = false
    @State private var errorMessage: String?

    private var canSave: Bool {
        !name.trimmingCharacters(in: .whitespaces).isEmpty && !design.isEmpty && !isSaving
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
                    trait("Gender", $design.gender, VoiceDesign.genders)
                    trait("Age", $design.age, VoiceDesign.ages)
                    trait("Pitch", $design.pitch, VoiceDesign.pitches)
                    trait("Style", $design.style, VoiceDesign.styles)
                    trait("English accent", $design.accent, VoiceDesign.accents)
                } footer: {
                    Text("Choose at least one trait. Saving can take a few minutes the first time.")
                }
                ErrorText(message: errorMessage)
            }
            .navigationTitle("Design a voice")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .cancellationAction) { Button("Cancel") { dismiss() } }
                ToolbarItem(placement: .confirmationAction) {
                    if isSaving {
                        ProgressView()
                    } else {
                        Button("Save") { Task { await save() } }.disabled(!canSave)
                    }
                }
            }
            .interactiveDismissDisabled(isSaving)
        }
    }

    private func trait(_ title: LocalizedStringKey, _ selection: Binding<String>, _ options: [String]) -> some View {
        Picker(title, selection: selection) {
            // The values are the server's words; the catalog translates what is shown.
            ForEach(options, id: \.self) { Text(LocalizedStringKey($0)).tag($0) }
        }
    }

    private func save() async {
        guard let client = model.client else { return }
        isSaving = true
        defer { isSaving = false }
        do {
            try await client.designVoice(name: name.trimmingCharacters(in: .whitespaces),
                                         language: language.rawValue, design: design)
            await model.refresh()
            dismiss()
        } catch {
            errorMessage = error.localizedDescription
        }
    }
}
