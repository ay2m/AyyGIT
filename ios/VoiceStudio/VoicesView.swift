import SwiftUI

struct VoicesView: View {
    @Environment(AppModel.self) private var model
    @State private var player = Player()
    @State private var loadingID: String?
    @State private var playError: String?
    @State private var addingVoice = false

    var body: some View {
        NavigationStack {
            List {
                ErrorText(message: playError ?? model.errorMessage)
                ForEach(model.voices) { voice in
                    Button {
                        Task { await play(voice) }
                    } label: {
                        HStack {
                            VStack(alignment: .leading) {
                                Text(voice.name).foregroundStyle(.primary)
                                if let language = voice.language {
                                    Text(SpeechLanguage(rawValue: language)?.title ?? language)
                                        .font(.caption)
                                        .foregroundStyle(.secondary)
                                }
                            }
                            Spacer()
                            if loadingID == voice.id { ProgressView() } else { Image(systemName: "play.circle") }
                        }
                    }
                }
            }
            .overlay {
                if model.voices.isEmpty, model.errorMessage == nil {
                    ContentUnavailableView("No voices yet", systemImage: "person.wave.2",
                                           description: Text("Tap + to record your first voice."))
                }
            }
            .refreshable { await model.refresh() }
            .navigationTitle("Voices")
            .toolbar {
                ToolbarItem(placement: .topBarLeading) {
                    Button("Disconnect", systemImage: "rectangle.portrait.and.arrow.right") { model.disconnect() }
                }
                ToolbarItem(placement: .topBarTrailing) {
                    Button("New voice", systemImage: "plus") { addingVoice = true }
                }
            }
            .sheet(isPresented: $addingVoice) { NewVoiceView() }
        }
    }

    private func play(_ voice: Voice) async {
        guard let client = model.client else { return }
        loadingID = voice.id
        defer { loadingID = nil }
        do {
            try player.play(await client.voiceAudio(id: voice.id))
            playError = nil
        } catch {
            playError = error.localizedDescription
        }
    }
}
