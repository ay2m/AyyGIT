import SwiftUI

struct VoicesView: View {
    @Environment(AppModel.self) private var model
    @State private var player = Player()
    @State private var loadingID: String?
    @State private var playError: String?
    @State private var addingVoice = false
    @State private var designingVoice = false
    @State private var search = ""
    @State private var renaming: Voice?
    @State private var newName = ""
    @State private var deleting: Voice?

    private var shown: [Voice] {
        search.isEmpty ? model.voices : model.voices.filter { $0.name.localizedStandardContains(search) }
    }

    var body: some View {
        NavigationStack {
            List {
                ErrorText(message: playError ?? model.errorMessage)
                ForEach(shown) { voice in
                    Button {
                        Task { await play(voice) }
                    } label: {
                        HStack {
                            VStack(alignment: .leading) {
                                Text(voice.name).foregroundStyle(Color.primary)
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
                    .swipeActions(allowsFullSwipe: false) {
                        Button("Delete", systemImage: "trash") { deleting = voice }.tint(.red)
                        Button("Rename", systemImage: "pencil") {
                            newName = voice.name
                            renaming = voice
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
            .searchable(text: $search)
            .refreshable { await model.refresh() }
            .alert("Rename", isPresented: Binding(get: { renaming != nil }, set: { if !$0 { renaming = nil } }),
                   presenting: renaming) { voice in
                TextField("Name", text: $newName)
                Button("Save") {
                    let name = newName.trimmingCharacters(in: .whitespaces)
                    if !name.isEmpty { Task { await change { try await $0.renameVoice(id: voice.id, to: name) } } }
                }
                Button("Cancel", role: .cancel) {}
            }
            .confirmationDialog("Delete this voice from your computer? This can't be undone.",
                                isPresented: Binding(get: { deleting != nil }, set: { if !$0 { deleting = nil } }),
                                titleVisibility: .visible, presenting: deleting) { voice in
                Button("Delete \(voice.name)", role: .destructive) {
                    Task { await change { try await $0.deleteVoice(id: voice.id) } }
                }
            }
            .navigationTitle("Voices")
            .toolbar {
                ToolbarItem(placement: .topBarLeading) {
                    Button("Disconnect", systemImage: "rectangle.portrait.and.arrow.right") { model.disconnect() }
                }
                ToolbarItem(placement: .topBarTrailing) {
                    Menu("New voice", systemImage: "plus") {
                        Button("Record or import", systemImage: "mic") { addingVoice = true }
                        Button("Design a voice", systemImage: "slider.horizontal.3") { designingVoice = true }
                    }
                }
            }
            .sheet(isPresented: $addingVoice) { NewVoiceView() }
            .sheet(isPresented: $designingVoice) { DesignVoiceView() }
        }
    }

    private func change(_ work: (APIClient) async throws -> Void) async {
        guard let client = model.client else { return }
        do {
            try await work(client)
            playError = nil
            await model.refresh()
        } catch {
            playError = error.localizedDescription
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
