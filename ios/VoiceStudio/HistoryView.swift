import CoreTransferable
import SwiftUI
import UniformTypeIdentifiers

struct HistoryView: View {
    @Environment(AppModel.self) private var model
    @State private var player = Player()
    @State private var takes: [Take] = []
    @State private var loadingID: String?
    @State private var errorMessage: String?
    @State private var deleting: Take?
    @State private var starredOnly = false

    private var shown: [Take] { starredOnly ? takes.filter(\.isStarred) : takes }

    var body: some View {
        NavigationStack {
            List {
                ErrorText(message: errorMessage)
                ForEach(shown) { take in row(take) }
            }
            .overlay {
                if shown.isEmpty, errorMessage == nil {
                    ContentUnavailableView("Nothing here yet", systemImage: "clock",
                                           description: Text("Speech you generate appears here."))
                }
            }
            .navigationTitle("History")
            .toolbar {
                Toggle("Starred only", systemImage: starredOnly ? "star.fill" : "star", isOn: $starredOnly)
            }
            .refreshable { await load() }
            .task { await load() }
            .confirmationDialog("Delete this recording from your computer?",
                                isPresented: Binding(get: { deleting != nil }, set: { if !$0 { deleting = nil } }),
                                titleVisibility: .visible, presenting: deleting) { take in
                Button("Delete", role: .destructive) { Task { await delete(take) } }
            }
        }
    }

    private func row(_ take: Take) -> some View {
        Button {
            Task { await play(take) }
        } label: {
            HStack {
                VStack(alignment: .leading) {
                    Text(take.text ?? "").lineLimit(2).foregroundStyle(Color.primary)
                    HStack {
                        if let voice = model.voices.first(where: { $0.id == take.profileID }) { Text(voice.name) }
                        if let created = take.createdAt {
                            Text(Date(timeIntervalSince1970: created), format: .relative(presentation: .named))
                        }
                    }
                    .font(.caption)
                    .foregroundStyle(.secondary)
                }
                Spacer()
                if take.isStarred { Image(systemName: "star.fill").foregroundStyle(.yellow) }
                if loadingID == take.id { ProgressView() } else { Image(systemName: "play.circle") }
            }
        }
        .swipeActions(edge: .trailing, allowsFullSwipe: false) {
            Button("Delete", systemImage: "trash") { deleting = take }.tint(.red)
        }
        .swipeActions(edge: .leading) {
            Button(take.isStarred ? "Unstar" : "Star", systemImage: take.isStarred ? "star.slash" : "star") {
                Task { await toggleStar(take) }
            }
            .tint(.yellow)
        }
        .contextMenu {
            if let client = model.client, let path = take.audioPath {
                ShareLink(item: RemoteTake(client: client, path: path), preview: SharePreview(take.text ?? "VoiceStudio"))
            }
        }
    }

    private func load() async {
        guard let client = model.client else { return }
        do {
            takes = try await client.history()
            errorMessage = nil
        } catch {
            errorMessage = error.localizedDescription
        }
    }

    private func play(_ take: Take) async {
        guard let client = model.client, let path = take.audioPath else { return }
        loadingID = take.id
        defer { loadingID = nil }
        await attempt { try player.play(await client.takeAudio(path: path)) }
    }

    private func toggleStar(_ take: Take) async {
        guard let client = model.client else { return }
        await attempt {
            try await client.setStarred(!take.isStarred, takeID: take.id)
            if let index = takes.firstIndex(where: { $0.id == take.id }) { takes[index].isStarred.toggle() }
        }
    }

    private func delete(_ take: Take) async {
        guard let client = model.client else { return }
        await attempt {
            try await client.deleteTake(id: take.id)
            takes.removeAll { $0.id == take.id }
        }
    }

    private func attempt(_ work: () async throws -> Void) async {
        do {
            try await work()
            errorMessage = nil
        } catch {
            errorMessage = error.localizedDescription
        }
    }
}

/// Downloads a take only when someone actually shares it.
private struct RemoteTake: Transferable {
    let client: APIClient
    let path: String

    static var transferRepresentation: some TransferRepresentation {
        DataRepresentation(exportedContentType: .wav) { try await $0.client.takeAudio(path: $0.path) }
            .suggestedFileName("VoiceStudio.wav")
    }
}
