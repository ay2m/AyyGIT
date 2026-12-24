import SwiftUI

/// Browse, search, preview, and add voices from VoiceStudio's built-in archetype gallery.
struct ArchetypeGalleryView: View {
    @Environment(AppModel.self) private var model
    @Environment(\.dismiss) private var dismiss
    @State private var archetypes: [Archetype] = []
    @State private var search = ""
    @State private var featuredOnly = true
    @State private var isLoading = false
    @State private var loadingPreviewID: String?
    @State private var addingID: String?
    @State private var addedIDs: Set<String> = []
    @State private var errorMessage: String?

    var body: some View {
        NavigationStack {
            List {
                ErrorText(message: errorMessage)
                if isLoading, archetypes.isEmpty {
                    HStack {
                        Spacer()
                        ProgressView()
                        Spacer()
                    }
                } else {
                    Section {
                        ForEach(archetypes) { archetype in
                            row(archetype)
                        }
                    } footer: {
                        if !model.canManage { ComputerOnlyNote() }
                    }
                }
            }
            .overlay {
                if !isLoading, archetypes.isEmpty, errorMessage == nil {
                    ContentUnavailableView(
                        "No gallery voices found",
                        systemImage: "sparkles",
                        description: Text("Try searching with different keywords or showing all voices.")
                    )
                }
            }
            .searchable(text: $search, prompt: "Search voice gallery")
            .navigationTitle("Voice gallery")
            .inlineNavigationTitle()
            .toolbar {
                ToolbarItem(placement: .cancellationAction) {
                    Button("Done") { dismiss() }
                }
                ToolbarItem(placement: .primaryAction) {
                    Toggle("Featured", systemImage: featuredOnly ? "star.fill" : "star", isOn: $featuredOnly)
                }
            }
            .task(id: "\(featuredOnly)-\(search)") {
                await load()
            }
        }
    }

    private func row(_ archetype: Archetype) -> some View {
        let key = "archetype:\(archetype.id)"
        let isPlaying = model.player.isActive(id: key)
        let isAdded = addedIDs.contains(archetype.id)

        return VStack(alignment: .leading, spacing: 6) {
            HStack(spacing: 12) {
                Button {
                    Task { await togglePreview(archetype) }
                } label: {
                    HStack(spacing: 12) {
                        Text(archetype.icon ?? "🎙️")
                            .font(.title3)
                            .frame(width: 34, height: 34)
                            .background(
                                RoundedRectangle(cornerRadius: 8, style: .continuous)
                                    .fill(Color.accentColor.opacity(isPlaying ? 0.25 : 0.1))
                            )

                        VStack(alignment: .leading, spacing: 2) {
                            Text(archetype.name)
                                .foregroundStyle(Color.primary)
                                .fontWeight(isPlaying ? .semibold : .regular)
                            if let instruct = archetype.instruct, !instruct.isEmpty {
                                Text(instruct)
                                    .font(.caption)
                                    .foregroundStyle(.secondary)
                                    .lineLimit(2)
                            }
                            if let language = archetype.language {
                                Text(SpeechLanguage.fromServerCode(language)?.title ?? language)
                                    .font(.caption2)
                                    .foregroundStyle(.tertiary)
                            }
                        }
                    }
                }
                .buttonStyle(.plain)

                Spacer()

                if loadingPreviewID == archetype.id {
                    ProgressView()
                } else {
                    Button {
                        Task { await togglePreview(archetype) }
                    } label: {
                        Image(systemName: isPlaying ? "stop.circle.fill" : "play.circle")
                            .font(.title3)
                    }
                    .buttonStyle(.borderless)
                }

                if addingID == archetype.id {
                    ProgressView()
                } else if isAdded {
                    Image(systemName: "checkmark.circle.fill")
                        .foregroundStyle(.green)
                } else {
                    Button("Add") {
                        Task { await add(archetype) }
                    }
                    .buttonStyle(.borderedProminent)
                    .controlSize(.small)
                    .disabled(!model.canManage)
                }
            }

            if isPlaying {
                ProgressView(value: model.player.progress)
                    .tint(.accentColor)
            }
        }
    }

    private func load() async {
        guard let client = model.client else { return }
        isLoading = true
        defer { isLoading = false }
        do {
            archetypes = try await client.archetypes(
                query: search.isEmpty ? nil : search,
                featuredOnly: featuredOnly && search.isEmpty
            )
            errorMessage = nil
        } catch {
            errorMessage = error.localizedDescription
        }
    }

    private func togglePreview(_ archetype: Archetype) async {
        let key = "archetype:\(archetype.id)"
        if model.player.isActive(id: key) {
            model.player.stop()
            return
        }
        guard let client = model.client else { return }
        if let cached = model.cachedAudio(forKey: key) {
            do {
                try model.player.play(cached, id: key)
                errorMessage = nil
            } catch {
                errorMessage = error.localizedDescription
            }
            return
        }
        loadingPreviewID = archetype.id
        defer { loadingPreviewID = nil }
        do {
            let data = try await client.archetypePreview(id: archetype.id)
            model.storeAudio(data, forKey: key)
            try model.player.play(data, id: key)
            errorMessage = nil
        } catch {
            errorMessage = error.localizedDescription
        }
    }

    private func add(_ archetype: Archetype) async {
        guard let client = model.client else { return }
        addingID = archetype.id
        defer { addingID = nil }
        do {
            try await client.useArchetype(id: archetype.id)
            addedIDs.insert(archetype.id)
            await model.refresh()
            errorMessage = nil
        } catch {
            errorMessage = error.localizedDescription
        }
    }
}

/// Blends 2 to 5 existing voices with custom weights into a brand-new merged voice.
struct MergeVoicesView: View {
    @Environment(AppModel.self) private var model
    @Environment(\.dismiss) private var dismiss
    @State private var name = ""
    @State private var language = SpeechLanguage.arabic
    @State private var selectedIDs: [String] = []
    @State private var weights: [String: Double] = [:]
    @State private var isMerging = false
    @State private var errorMessage: String?

    private var canMerge: Bool {
        !name.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty
            && (2...5).contains(selectedIDs.count)
            && !isMerging
    }

    private var totalWeight: Double {
        let sum = selectedIDs.reduce(0.0) { $0 + (weights[$1] ?? 1.0) }
        return sum > 0 ? sum : 1.0
    }

    var body: some View {
        NavigationStack {
            Form {
                Section {
                    TextField("Merged voice name", text: $name)
                    Picker("Language", selection: $language) {
                        ForEach(SpeechLanguage.allCases) { Text($0.title).tag($0) }
                    }
                }

                Section {
                    if model.voices.count < 2 {
                        Text("Add at least two voices first to blend them together.")
                            .foregroundStyle(.secondary)
                    } else {
                        ForEach(model.voices) { voice in
                            let isSelected = selectedIDs.contains(voice.id)
                            VStack(alignment: .leading, spacing: 6) {
                                Button {
                                    toggleSelection(voice.id)
                                } label: {
                                    HStack {
                                        Image(systemName: isSelected ? "checkmark.circle.fill" : "circle")
                                            .foregroundStyle(isSelected ? Color.accentColor : Color.secondary)
                                        Text(voice.name)
                                            .foregroundStyle(Color.primary)
                                        Spacer()
                                        if isSelected {
                                            let pct = Int(((weights[voice.id] ?? 1.0) / totalWeight) * 100)
                                            Text("\(pct)%")
                                                .font(.caption)
                                                .monospacedDigit()
                                                .foregroundStyle(.secondary)
                                        }
                                    }
                                }
                                .buttonStyle(.plain)

                                if isSelected {
                                    Slider(
                                        value: Binding(
                                            get: { weights[voice.id] ?? 1.0 },
                                            set: { weights[voice.id] = $0 }
                                        ),
                                        in: 0.1...2.0,
                                        step: 0.1
                                    )
                                }
                            }
                        }
                    }
                } header: {
                    Text("Select 2 to 5 voices")
                } footer: {
                    Text("Adjust each slider to control how strongly that voice shapes the blended result.")
                }

                ErrorText(message: errorMessage)
            }
            .navigationTitle("Merge voices")
            .inlineNavigationTitle()
            .toolbar {
                ToolbarItem(placement: .cancellationAction) {
                    Button("Cancel") { dismiss() }
                }
                ToolbarItem(placement: .confirmationAction) {
                    if isMerging {
                        ProgressView()
                    } else {
                        Button("Merge") { Task { await merge() } }
                            .disabled(!canMerge)
                    }
                }
            }
            .interactiveDismissDisabled(isMerging)
        }
    }

    private func toggleSelection(_ id: String) {
        if let index = selectedIDs.firstIndex(of: id) {
            selectedIDs.remove(at: index)
        } else if selectedIDs.count < 5 {
            selectedIDs.append(id)
            if weights[id] == nil { weights[id] = 1.0 }
        }
    }

    private func merge() async {
        guard let client = model.client else { return }
        isMerging = true
        defer { isMerging = false }
        let orderedWeights = selectedIDs.map { (weights[$0] ?? 1.0) / totalWeight }
        do {
            try await client.mergeVoices(
                voiceIDs: selectedIDs,
                weights: orderedWeights,
                name: name.trimmingCharacters(in: .whitespacesAndNewlines),
                language: language.rawValue
            )
            await model.refresh()
            dismiss()
        } catch {
            errorMessage = error.localizedDescription
        }
    }
}
