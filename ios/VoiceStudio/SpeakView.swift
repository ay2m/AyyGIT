import SwiftUI

struct SpeakView: View {
    @Environment(AppModel.self) private var model
    @State private var player = Player()
    @State private var text = ""
    @State private var voiceID: String?
    @State private var language = SpeechLanguage.auto
    @State private var speed = 1.0
    @State private var isGenerating = false
    @State private var errorMessage: String?
    @State private var audio: Data?
    @State private var file: URL?
    @FocusState private var editing: Bool

    /// The chosen voice if it still exists, otherwise the first one.
    private var selectedID: String? {
        model.voices.contains { $0.id == voiceID } ? voiceID : model.voices.first?.id
    }

    private var canGenerate: Bool {
        !isGenerating && selectedID != nil && !text.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty
    }

    var body: some View {
        NavigationStack {
            Form {
                Section("Text") {
                    TextField("Type what the voice should say", text: $text, axis: .vertical)
                        .lineLimit(4...10)
                        .focused($editing)
                }
                Section {
                    Picker("Voice", selection: Binding(get: { selectedID }, set: { voiceID = $0 })) {
                        if model.voices.isEmpty { Text("No voices yet").tag(String?.none) }
                        ForEach(model.voices) { Text($0.name).tag(Optional($0.id)) }
                    }
                    Picker("Language", selection: $language) {
                        ForEach(SpeechLanguage.allCases) { Text($0.title).tag($0) }
                    }
                    LabeledContent("Speed") {
                        Text(speed, format: .number.precision(.fractionLength(1))) + Text(verbatim: "×")
                    }
                    Slider(value: $speed, in: 0.5...2, step: 0.1) { Text("Speed") }
                }
                Section {
                    Button {
                        Task { await generate() }
                    } label: {
                        if isGenerating { ProgressView() } else { Label("Generate", systemImage: "waveform") }
                    }
                    .disabled(!canGenerate)
                    if let audio, let file {
                        Button("Play", systemImage: "play.circle") { play(audio) }
                        ShareLink("Share", item: file)
                    }
                    ErrorText(message: errorMessage)
                }
            }
            .navigationTitle("Speak")
            .toolbar {
                ToolbarItemGroup(placement: .keyboard) {
                    Spacer()
                    Button("Done") { editing = false }
                }
            }
        }
    }

    private func generate() async {
        guard let client = model.client, let id = selectedID else { return }
        editing = false
        isGenerating = true
        defer { isGenerating = false }
        do {
            let result = try await client.generate(text: text, voiceID: id, language: language.rawValue, speed: speed)
            let url = URL.temporaryDirectory.appending(path: "VoiceStudio.wav")
            try result.write(to: url, options: .atomic)
            audio = result
            file = url
            errorMessage = nil
            play(result)
        } catch {
            errorMessage = error.localizedDescription
        }
    }

    private func play(_ data: Data) {
        do { try player.play(data) } catch { errorMessage = error.localizedDescription }
    }
}
