import SwiftUI

struct DesignVoiceView: View {
    @Environment(AppModel.self) private var model
    @Environment(\.dismiss) private var dismiss
    @State private var name = ""
    @State private var language = SpeechLanguage.auto
    @State private var design = VoiceDesign()
    @State private var descriptionPrompt = ""
    @State private var isDescribing = false
    @State private var describeFeedback: String?
    @State private var isSaving = false
    @State private var saveTask: Task<Void, Never>?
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
                    TextField("e.g. warm elderly british narrator", text: $descriptionPrompt, axis: .vertical)
                        .lineLimit(2...4)
                    Button {
                        Task { await parseDescription() }
                    } label: {
                        if isDescribing {
                            HStack {
                                ProgressView()
                                Text("Analyzing description…")
                                    .foregroundStyle(.secondary)
                            }
                        } else {
                            Label("Fill traits from description", systemImage: "wand.and.stars")
                        }
                    }
                    .disabled(isDescribing || descriptionPrompt.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty)

                    if let describeFeedback {
                        Text(describeFeedback)
                            .font(.caption)
                            .foregroundStyle(.secondary)
                    }
                } header: {
                    Text("Describe in your own words")
                }

                Section("Quick presets") {
                    ScrollView(.horizontal, showsIndicators: false) {
                        HStack(spacing: 8) {
                            ForEach(VoiceDesign.presets) { preset in
                                let isSelected = design == preset.design
                                Button {
                                    design = preset.design
                                    if name.trimmingCharacters(in: .whitespaces).isEmpty {
                                        name = preset.title
                                    }
                                } label: {
                                    Label(preset.title, systemImage: preset.symbol)
                                }
                                .buttonStyle(.bordered)
                                .controlSize(.small)
                                .tint(isSelected ? .accentColor : .secondary)
                            }
                        }
                        .padding(.vertical, 2)
                    }

                    HStack {
                        Button("Randomize", systemImage: "dice") {
                            design = VoiceDesign.random()
                        }
                        .buttonStyle(.borderless)
                        Spacer()
                        if !design.isEmpty {
                            Button("Reset", systemImage: "arrow.counterclockwise") {
                                design = VoiceDesign()
                            }
                            .buttonStyle(.borderless)
                            .foregroundStyle(.secondary)
                        }
                    }
                }

                Section {
                    trait("Gender", $design.gender, VoiceDesign.genders)
                    trait("Age", $design.age, VoiceDesign.ages)
                    trait("Pitch", $design.pitch, VoiceDesign.pitches)
                    trait("Style", $design.style, VoiceDesign.styles)
                    trait("English accent", $design.accent, VoiceDesign.accents)
                } header: {
                    Text("Traits")
                } footer: {
                    Text("Choose at least one trait. Saving can take a few minutes the first time.")
                }

                if !design.selectedTraits.isEmpty {
                    Section("Summary") {
                        ScrollView(.horizontal, showsIndicators: false) {
                            HStack(spacing: 6) {
                                ForEach(design.selectedTraits, id: \.self) { trait in
                                    Text(LocalizedStringKey(trait))
                                        .font(.caption)
                                        .padding(.horizontal, 10)
                                        .padding(.vertical, 5)
                                        .background(Capsule().fill(Color.accentColor.opacity(0.14)))
                                        .foregroundStyle(.tint)
                                }
                            }
                            .padding(.vertical, 2)
                        }
                    }
                }

                ErrorText(message: errorMessage)
            }
            .navigationTitle("Design a voice")
            .inlineNavigationTitle()
            .toolbar {
                ToolbarItem(placement: .cancellationAction) {
                    Button("Cancel") {
                        saveTask?.cancel()
                        dismiss()
                    }
                }
                ToolbarItem(placement: .confirmationAction) {
                    if isSaving {
                        ProgressView()
                    } else {
                        Button("Save") {
                            saveTask = Task { await save() }
                        }
                        .disabled(!canSave)
                    }
                }
            }
            .interactiveDismissDisabled(isSaving)
            .onDisappear { saveTask?.cancel() }
        }
    }

    private func trait(_ title: LocalizedStringKey, _ selection: Binding<String>, _ options: [String]) -> some View {
        Picker(title, selection: selection) {
            // The values are the server's words; the catalog translates what is shown.
            ForEach(options, id: \.self) { Text(LocalizedStringKey($0)).tag($0) }
        }
    }

    private func parseDescription() async {
        guard let client = model.client else { return }
        isDescribing = true
        errorMessage = nil
        defer { isDescribing = false }
        do {
            let result = try await client.describeVoice(description: descriptionPrompt)
            design.apply(described: result)
            if result.instruct.isEmpty {
                describeFeedback = String(localized: "Couldn't match traits from that description.")
            } else {
                describeFeedback = String(localized: "Applied: \(result.instruct)")
            }
        } catch {
            errorMessage = error.localizedDescription
        }
    }

    private func save() async {
        guard let client = model.client else { return }
        isSaving = true
        errorMessage = nil
        defer {
            isSaving = false
            saveTask = nil
        }
        do {
            try await client.designVoice(name: name.trimmingCharacters(in: .whitespaces),
                                         language: language.rawValue, design: design)
            try Task.checkCancellation()
            await model.refresh()
            dismiss()
        } catch is CancellationError {
            // User cancelled intentionally.
        } catch {
            errorMessage = error.localizedDescription
        }
    }
}
