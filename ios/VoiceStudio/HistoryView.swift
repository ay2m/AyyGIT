import CoreTransferable
import SwiftUI
import UniformTypeIdentifiers

struct HistoryView: View {
    @Environment(AppModel.self) private var model
    @State private var takes: [Take] = []
    @State private var loadingID: String?
    @State private var errorMessage: String?
    @State private var deleting: Take?
    @State private var confirmingClearAll = false
    @State private var starredOnly = false
    @State private var voiceFilterID: String?
    @State private var search = ""

    private var shown: [Take] {
        takes.filter { take in
            if starredOnly, !take.isStarred { return false }
            if let voiceFilterID, take.profileID != voiceFilterID { return false }
            guard !search.isEmpty else { return true }
            if let text = take.text, text.localizedStandardContains(search) { return true }
            if let voice = voiceName(for: take), voice.localizedStandardContains(search) { return true }
            return false
        }
    }

    var body: some View {
        NavigationStack {
            List {
                ErrorText(message: errorMessage)
                if model.canManage {
                    ForEach(shown) { take in row(take) }
                } else if !shown.isEmpty {
                    Section {
                        ForEach(shown) { take in row(take) }
                    } footer: {
                        ComputerOnlyNote()
                    }
                }
            }
            .overlay {
                if takes.isEmpty, errorMessage == nil {
                    ContentUnavailableView("Nothing here yet", systemImage: "clock",
                                           description: Text("Speech you generate appears here."))
                } else if shown.isEmpty, errorMessage == nil {
                    if !search.isEmpty {
                        ContentUnavailableView.search(text: search)
                    } else {
                        ContentUnavailableView("No matching recordings", systemImage: "line.3.horizontal.decrease.circle",
                                               description: Text("Try clearing your filters."))
                    }
                }
            }
            .searchable(text: $search, prompt: "Search history")
            .navigationTitle("History")
            .toolbar {
                ToolbarItemGroup(placement: .primaryAction) {
                    if !model.voices.isEmpty {
                        Menu {
                            Picker("Voice", selection: $voiceFilterID) {
                                Text("All voices").tag(String?.none)
                                ForEach(model.voices) { voice in
                                    Text(voice.name).tag(Optional(voice.id))
                                }
                            }
                        } label: {
                            Image(systemName: voiceFilterID == nil ? "person.crop.circle" : "person.crop.circle.fill")
                        }
                        .accessibilityLabel("Filter by voice")
                    }

                    Toggle("Starred only", systemImage: starredOnly ? "star.fill" : "star", isOn: $starredOnly)

                    if !takes.isEmpty, model.backend == .voiceStudio, model.canManage {
                        Button("Clear all", systemImage: "trash") {
                            confirmingClearAll = true
                        }
                    }
                }
            }
            .refreshable { await load() }
            .task { await load() }
            .onChange(of: model.historyRefreshToken) { _, _ in
                Task { await load() }
            }
            .confirmationDialog("Delete this recording from your computer?",
                                isPresented: Binding(get: { deleting != nil }, set: { if !$0 { deleting = nil } }),
                                titleVisibility: .visible, presenting: deleting) { take in
                Button("Delete", role: .destructive) { Task { await delete(take) } }
            }
            .confirmationDialog("Clear all history recordings from your computer?",
                                isPresented: $confirmingClearAll,
                                titleVisibility: .visible) {
                Button("Clear all", role: .destructive) { Task { await clearAll() } }
            }
        }
    }

    private func row(_ take: Take) -> some View {
        let playID = cacheKey(for: take)
        let isPlaying = model.player.isActive(id: playID)

        return VStack(alignment: .leading, spacing: 6) {
            Button {
                Task { await togglePlay(take) }
            } label: {
                HStack {
                    VStack(alignment: .leading, spacing: 3) {
                        Text(take.text ?? "")
                            .lineLimit(2)
                            .foregroundStyle(Color.primary)
                            .fontWeight(isPlaying ? .semibold : .regular)
                        HStack(spacing: 6) {
                            if let voice = voiceName(for: take) {
                                Text(voice)
                            }
                            if let created = take.createdAt {
                                if voiceName(for: take) != nil { Text(verbatim: "•") }
                                Text(Date(timeIntervalSince1970: created), format: .relative(presentation: .named))
                            }
                        }
                        .font(.caption)
                        .foregroundStyle(.secondary)
                    }
                    Spacer()
                    if take.isStarred { Image(systemName: "star.fill").foregroundStyle(.yellow) }
                    if loadingID == take.id {
                        ProgressView()
                    } else if isPlaying {
                        Image(systemName: "stop.circle.fill")
                            .font(.title3)
                            .foregroundStyle(.tint)
                    } else {
                        Image(systemName: "play.circle")
                            .font(.title3)
                    }
                }
            }

            if isPlaying {
                ProgressView(value: model.player.progress)
                    .tint(.accentColor)
            }
        }
        .swipeActions(edge: .trailing, allowsFullSwipe: false) {
            if model.canManage {
                Button("Delete", systemImage: "trash") { deleting = take }.tint(.red)
            }
        }
        .swipeActions(edge: .leading) {
            if model.canManage {
                Button(take.isStarred ? "Unstar" : "Star", systemImage: take.isStarred ? "star.slash" : "star") {
                    Task { await toggleStar(take) }
                }
                .tint(.yellow)
            }
        }
        .contextMenu {
            Button(isPlaying ? "Stop" : "Play", systemImage: isPlaying ? "stop.circle" : "play.circle") {
                Task { await togglePlay(take) }
            }
            if let text = take.text, !text.isEmpty {
                Button("Speak again", systemImage: "text.bubble") {
                    model.speak(text: text, voiceID: take.profileID)
                }
                Button("Copy text", systemImage: "doc.on.doc") {
                    Clipboard.copy(text)
                }
            }
            if model.canManage {
                Button(take.isStarred ? "Unstar" : "Star", systemImage: take.isStarred ? "star.slash" : "star") {
                    Task { await toggleStar(take) }
                }
            }
            if let client = model.client, let path = take.audioPath {
                ShareLink(item: RemoteTake(client: client, path: path), preview: SharePreview(take.text ?? "AyyGit"))
            }
            if model.canManage {
                Divider()
                Button("Delete", systemImage: "trash", role: .destructive) {
                    deleting = take
                }
            }
        }
    }

    private func voiceName(for take: Take) -> String? {
        model.voices.first { $0.id == take.profileID }?.name
    }

    private func cacheKey(for take: Take) -> String {
        "take:\(take.id)"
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

    private func togglePlay(_ take: Take) async {
        let key = cacheKey(for: take)
        if model.player.isActive(id: key) {
            model.player.stop()
            return
        }
        guard let client = model.client, let path = take.audioPath else { return }
        if let cached = model.cachedAudio(forKey: key) {
            await attempt { try model.player.play(cached, id: key) }
            return
        }
        loadingID = take.id
        defer { loadingID = nil }
        await attempt {
            let data = try await client.takeAudio(path: path)
            model.storeAudio(data, forKey: key)
            try model.player.play(data, id: key)
        }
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
        let key = cacheKey(for: take)
        if model.player.isActive(id: key) { model.player.stop() }
        model.removeCachedAudio(forKey: key)
        await attempt {
            try await client.deleteTake(id: take.id)
            takes.removeAll { $0.id == take.id }
        }
    }

    private func clearAll() async {
        guard let client = model.client else { return }
        model.player.stop()
        await attempt {
            try await client.clearHistory()
            takes.removeAll()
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
            .suggestedFileName("AyyGit.wav")
    }
}
