import CoreTransferable
import SwiftUI
import UniformTypeIdentifiers

struct VoicesView: View {
    private enum KindFilter: String, CaseIterable, Identifiable {
        case all
        case cloned
        case designed
        case merged

        var id: String { rawValue }

        var title: String {
            switch self {
            case .all: String(localized: "All voices")
            case .cloned: String(localized: "Cloned")
            case .designed: String(localized: "Designed")
            case .merged: String(localized: "Merged")
            }
        }
    }

    @Environment(AppModel.self) private var model
    @State private var loadingID: String?
    @State private var playError: String?
    @State private var addingVoice = false
    @State private var designingVoice = false
    @State private var browsingGallery = false
    @State private var mergingVoices = false
    @State private var search = ""
    @State private var kindFilter: KindFilter = .all
    @State private var renaming: Voice?
    @State private var newName = ""
    @State private var deleting: Voice?

    private var shown: [Voice] {
        model.voices.filter { voice in
            let matchesKind: Bool = switch kindFilter {
            case .all: true
            case .cloned: !voice.isDesigned && !voice.isMerged
            case .designed: voice.isDesigned
            case .merged: voice.isMerged
            }
            guard matchesKind else { return false }
            guard !search.isEmpty else { return true }
            if voice.name.localizedStandardContains(search) { return true }
            if let desc = voice.description, desc.localizedStandardContains(search) { return true }
            if let lang = voice.displayLanguage, lang.localizedStandardContains(search) { return true }
            if let rawLang = voice.language, rawLang.localizedStandardContains(search) { return true }
            return false
        }
    }

    var body: some View {
        NavigationStack {
            List {
                ErrorText(message: playError ?? model.errorMessage)
                ForEach(shown) { voice in
                    voiceRow(voice)
                }
            }
            .overlay {
                if model.voices.isEmpty, model.errorMessage == nil {
                    ContentUnavailableView("No voices yet", systemImage: "person.wave.2",
                                           description: Text("Tap + to record, design, or browse your first voice."))
                } else if shown.isEmpty, model.errorMessage == nil {
                    ContentUnavailableView.search(text: search)
                }
            }
            .searchable(text: $search, prompt: "Search voices")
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
                    Task { await delete(voice) }
                }
            }
            .navigationTitle("Voices")
            .toolbar {
                ToolbarItem(placement: .cancellationAction) {
                    Menu {
                        if let host = model.connectedHost {
                            Label("\(host) (\(model.backend.shortTitle))", systemImage: "desktopcomputer")
                        }
                        Button("Refresh", systemImage: "arrow.clockwise") {
                            Task { await model.refresh() }
                        }
                        Divider()
                        Button("Disconnect", systemImage: "rectangle.portrait.and.arrow.right", role: .destructive) {
                            model.disconnect()
                        }
                    } label: {
                        Image(systemName: "server.rack")
                    }
                    .accessibilityLabel("Server")
                }
                ToolbarItemGroup(placement: .primaryAction) {
                    if !model.voices.isEmpty {
                        Menu {
                            Picker("Filter", selection: $kindFilter) {
                                ForEach(KindFilter.allCases) { filter in
                                    Text(filter.title).tag(filter)
                                }
                            }
                        } label: {
                            Image(systemName: kindFilter == .all ? "line.3.horizontal.decrease.circle" : "line.3.horizontal.decrease.circle.fill")
                        }
                        .accessibilityLabel("Filter voices")
                    }
                    Menu("New voice", systemImage: "plus") {
                        Button("Record or import", systemImage: "mic") { addingVoice = true }
                        if model.backend == .voiceStudio {
                            Button("Design a voice", systemImage: "slider.horizontal.3") { designingVoice = true }
                            Button("Voice gallery", systemImage: "sparkles") { browsingGallery = true }
                        }
                        if model.voices.count >= 2 {
                            Button("Merge voices", systemImage: "arrow.triangle.merge") { mergingVoices = true }
                        }
                    }
                }
            }
            .sheet(isPresented: $addingVoice) { NewVoiceView() }
            .sheet(isPresented: $designingVoice) { DesignVoiceView() }
            .sheet(isPresented: $browsingGallery) { ArchetypeGalleryView() }
            .sheet(isPresented: $mergingVoices) { MergeVoicesView() }
        }
    }

    private func voiceRow(_ voice: Voice) -> some View {
        let playID = cacheKey(for: voice)
        let isPlaying = model.player.isActive(id: playID)

        return VStack(alignment: .leading, spacing: 6) {
            Button {
                Task { await togglePlay(voice) }
            } label: {
                HStack(spacing: 12) {
                    Image(systemName: voice.kindSymbol)
                        .font(.body)
                        .foregroundStyle(isPlaying ? Color.white : Color.accentColor)
                        .frame(width: 34, height: 34)
                        .background(
                            RoundedRectangle(cornerRadius: 8, style: .continuous)
                                .fill(isPlaying ? Color.accentColor : Color.accentColor.opacity(0.12))
                        )

                    VStack(alignment: .leading, spacing: 2) {
                        Text(voice.name)
                            .foregroundStyle(Color.primary)
                            .fontWeight(isPlaying ? .semibold : .regular)
                        HStack(spacing: 6) {
                            if let language = voice.displayLanguage {
                                Text(language)
                                Text(verbatim: "•")
                            }
                            Text(voice.kindTitle)
                            if let score = voice.qualityScore {
                                Text(verbatim: "•")
                                Text("\(Int(score))%")
                                    .monospacedDigit()
                            }
                        }
                        .font(.caption)
                        .foregroundStyle(.secondary)
                    }

                    Spacer()

                    if loadingID == voice.id {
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
        .swipeActions(edge: .leading) {
            Button("Speak", systemImage: "text.bubble") {
                model.speak(voiceID: voice.id)
            }
            .tint(.accentColor)
        }
        .swipeActions(edge: .trailing, allowsFullSwipe: false) {
            if model.canManage {
                Button("Delete", systemImage: "trash") { deleting = voice }.tint(.red)
            }
            if model.backend == .voiceStudio, model.canManage {
                Button("Rename", systemImage: "pencil") {
                    newName = voice.name
                    renaming = voice
                }
            }
        }
        .contextMenu {
            Button("Speak with this voice", systemImage: "text.bubble") {
                model.speak(voiceID: voice.id)
            }
            Button(isPlaying ? "Stop" : "Preview", systemImage: isPlaying ? "stop.circle" : "play.circle") {
                Task { await togglePlay(voice) }
            }
            if let client = model.client {
                ShareLink(
                    item: RemoteVoiceAudio(client: client, voiceID: voice.id, name: voice.name),
                    preview: SharePreview(voice.name)
                )
            }
            if model.canManage {
                Divider()
                if model.backend == .voiceStudio {
                    Button("Rename", systemImage: "pencil") {
                        newName = voice.name
                        renaming = voice
                    }
                }
                Button("Delete", systemImage: "trash", role: .destructive) {
                    deleting = voice
                }
            }
        }
    }

    private func cacheKey(for voice: Voice) -> String {
        "voice:\(voice.id)"
    }

    private func delete(_ voice: Voice) async {
        let key = cacheKey(for: voice)
        if model.player.isActive(id: key) { model.player.stop() }
        model.removeCachedAudio(forKey: key)
        await change { try await $0.deleteVoice(id: voice.id) }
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

    private func togglePlay(_ voice: Voice) async {
        let key = cacheKey(for: voice)
        if model.player.isActive(id: key) {
            model.player.stop()
            return
        }
        guard let client = model.client else { return }
        if let cached = model.cachedAudio(forKey: key) {
            do {
                try model.player.play(cached, id: key)
                playError = nil
            } catch {
                playError = error.localizedDescription
            }
            return
        }
        loadingID = voice.id
        defer { loadingID = nil }
        do {
            let data = try await client.voiceAudio(id: voice.id)
            model.storeAudio(data, forKey: key)
            try model.player.play(data, id: key)
            playError = nil
        } catch {
            playError = error.localizedDescription
        }
    }
}

/// Downloads a voice's reference sample only when someone actually shares it.
private struct RemoteVoiceAudio: Transferable {
    let client: APIClient
    let voiceID: String
    let name: String

    static var transferRepresentation: some TransferRepresentation {
        DataRepresentation(exportedContentType: .wav) { try await $0.client.voiceAudio(id: $0.voiceID) }
            .suggestedFileName { "\($0.name).wav" }
    }
}
