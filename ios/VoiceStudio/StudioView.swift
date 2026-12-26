import SwiftUI
import UniformTypeIdentifiers

/// Unified Studio hub combining the best tools from VoiceStudio & VoiceStudio-Integrated.
struct StudioView: View {
    @Environment(AppModel.self) private var model
    @State private var showingGallery = false
    @State private var showingMerge = false

    var body: some View {
        NavigationStack {
            List {
                Section("Voice creation & discovery") {
                    if model.backend == .voiceStudio {
                        Button {
                            showingGallery = true
                        } label: {
                            toolRow(
                                title: "Voice gallery",
                                subtitle: "Browse and preview curated studio voices",
                                symbol: "sparkles",
                                color: .purple
                            )
                        }
                    }

                    Button {
                        showingMerge = true
                    } label: {
                        toolRow(
                            title: "Merge voices",
                            subtitle: "Blend 2 to 5 voices with custom weights",
                            symbol: "arrow.triangle.merge",
                            color: .indigo
                        )
                    }
                }

                Section("Audio & AI tools") {
                    NavigationLink {
                        ConversationView()
                    } label: {
                        toolRow(
                            title: "AI voice conversation",
                            subtitle: "Talk naturally and hear spoken replies",
                            symbol: "bubble.left.and.bubble.right.fill",
                            color: .blue
                        )
                    }

                    NavigationLink {
                        HackrouterSettingsView()
                    } label: {
                        toolRow(
                            title: "Hackrouter AI",
                            subtitle: hackrouterSubtitle,
                            symbol: "brain",
                            color: .pink
                        )
                    }

                    if model.backend == .voiceStudio {
                        NavigationLink {
                            CleanAudioView()
                        } label: {
                            toolRow(
                                title: "Vocal cleaner",
                                subtitle: "Remove background noise with AI isolation",
                                symbol: "waveform.badge.magnifyingglass",
                                color: .teal
                            )
                        }
                        .disabled(!model.canManage)

                        NavigationLink {
                            PronunciationView()
                        } label: {
                            toolRow(
                                title: "Pronunciation dictionary",
                                subtitle: "Customize how names and terms are spoken",
                                symbol: "character.book.closed",
                                color: .orange
                            )
                        }
                        .disabled(!model.canManage)

                        NavigationLink {
                            WatermarkView()
                        } label: {
                            toolRow(
                                title: "Watermark inspector",
                                subtitle: "Check audio clips for AI watermarks",
                                symbol: "checkmark.shield",
                                color: .green
                            )
                        }
                    }
                }

                Section {
                    NavigationLink {
                        ServerMonitorView()
                    } label: {
                        toolRow(
                            title: "Server monitor",
                            subtitle: model.connectedHost ?? model.backend.title,
                            symbol: "cpu",
                            color: .gray
                        )
                    }
                    .disabled(!model.canManage)
                } header: {
                    Text("Server")
                } footer: {
                    if !model.canManage { ComputerOnlyNote() }
                }
            }
            .navigationTitle("Studio")
            .sheet(isPresented: $showingGallery) { ArchetypeGalleryView() }
            .sheet(isPresented: $showingMerge) { MergeVoicesView() }
        }
    }

    private var hackrouterSubtitle: String {
        if model.shouldUseHackrouterForConversation {
            if let balance = model.hackrouterAccount?.balance {
                return "\(model.hackrouterModelID) • $\(balance)"
            }
            return model.hackrouterModelID
        }
        if model.isHackrouterConfigured {
            return String(localized: "Configured (off for voice chat)")
        }
        return String(localized: "Add an API key to power AI voice replies")
    }

    private func toolRow(title: LocalizedStringKey, subtitle: LocalizedStringKey, symbol: String, color: Color) -> some View {
        HStack(spacing: 12) {
            Image(systemName: symbol)
                .font(.body)
                .foregroundStyle(.white)
                .frame(width: 34, height: 34)
                .background(RoundedRectangle(cornerRadius: 8, style: .continuous).fill(color.gradient))
            VStack(alignment: .leading, spacing: 2) {
                Text(title)
                    .foregroundStyle(Color.primary)
                Text(subtitle)
                    .font(.caption)
                    .foregroundStyle(.secondary)
            }
        }
        .padding(.vertical, 2)
    }

    private func toolRow(title: LocalizedStringKey, subtitle: String, symbol: String, color: Color) -> some View {
        HStack(spacing: 12) {
            Image(systemName: symbol)
                .font(.body)
                .foregroundStyle(.white)
                .frame(width: 34, height: 34)
                .background(RoundedRectangle(cornerRadius: 8, style: .continuous).fill(color.gradient))
            VStack(alignment: .leading, spacing: 2) {
                Text(title)
                    .foregroundStyle(Color.primary)
                Text(subtitle)
                    .font(.caption)
                    .foregroundStyle(.secondary)
            }
        }
        .padding(.vertical, 2)
    }
}

// MARK: - AI Voice Conversation

struct ConversationView: View {
    @Environment(AppModel.self) private var model
    @State private var recorder = Recorder()
    @State private var language = SpeechLanguage.arabic
    @State private var replyVoiceID: String?
    @State private var isProcessing = false
    @State private var errorMessage: String?

    private var selectedVoice: Voice? {
        model.voices.first { $0.id == replyVoiceID } ?? model.voices.first
    }

    var body: some View {
        Form {
            Section {
                Picker("Language", selection: $language) {
                    ForEach(SpeechLanguage.allCases.filter { $0 != .auto }) { lang in
                        Text(lang.title).tag(lang)
                    }
                }
                if !model.voices.isEmpty {
                    Picker("Reply voice", selection: Binding(get: { selectedVoice?.id }, set: { replyVoiceID = $0 })) {
                        ForEach(model.voices) { Text($0.name).tag(Optional($0.id)) }
                    }
                }
                NavigationLink {
                    HackrouterSettingsView()
                } label: {
                    LabeledContent("AI engine") {
                        if model.shouldUseHackrouterForConversation {
                            Text(verbatim: model.hackrouterModelID)
                                .foregroundStyle(.tint)
                                .lineLimit(1)
                        } else if model.backend == .integrated {
                            Text("Integrated server")
                                .foregroundStyle(.secondary)
                        } else {
                            Text("Set up Hackrouter")
                                .foregroundStyle(.secondary)
                        }
                    }
                }
                RecordButton(recorder: recorder)
                    .disabled(isProcessing)
                if isProcessing {
                    HStack {
                        ProgressView()
                        Text("Thinking & speaking…")
                            .foregroundStyle(.secondary)
                    }
                }
                ErrorText(message: errorMessage ?? recorder.errorMessage)
            } footer: {
                if model.shouldUseHackrouterForConversation {
                    Text("Record a message to transcribe it, generate an AI reply with hackrouter.ai, and speak it back in your chosen voice.")
                } else if model.backend == .integrated {
                    Text("Record a message to run full speech recognition, AI reply, and voice synthesis.")
                } else {
                    Text("Add a hackrouter.ai key for live AI replies, or record to transcribe and speak back in your chosen studio voice.")
                }
            }

            if !model.conversationTurns.isEmpty {
                Section {
                    ForEach(model.conversationTurns) { turn in
                        VStack(alignment: .leading, spacing: 8) {
                            VStack(alignment: .leading, spacing: 2) {
                                Text("You")
                                    .font(.caption2)
                                    .foregroundStyle(.secondary)
                                Text(turn.userText)
                            }
                            Divider()
                            VStack(alignment: .leading, spacing: 2) {
                                HStack {
                                    Text("AyyGit")
                                        .font(.caption2)
                                        .foregroundStyle(.tint)
                                    if let intent = turn.intent, !intent.isEmpty {
                                        Text(intent)
                                            .font(.caption2)
                                            .padding(.horizontal, 6)
                                            .padding(.vertical, 2)
                                            .background(Capsule().fill(Color.accentColor.opacity(0.12)))
                                    }
                                }
                                Text(turn.botText)
                            }
                            if let audio = turn.audio {
                                AudioPlayerBar(id: "conv:\(turn.id.uuidString)", data: audio, player: model.player) {
                                    errorMessage = $0
                                }
                            }
                        }
                        .padding(.vertical, 4)
                    }
                } header: {
                    HStack {
                        Text("Conversation")
                        Spacer()
                        Button("Clear all") {
                            model.conversationTurns.removeAll()
                        }
                        .font(.caption)
                        .textCase(nil)
                    }
                }
            }
        }
        .navigationTitle("AI voice conversation")
        .inlineNavigationTitle()
        .onChange(of: recorder.recording) { _, audio in
            if let audio { Task { await sendTurn(audio) } }
        }
        .onDisappear { recorder.stop() }
    }

    private func sendTurn(_ audio: Data) async {
        guard let client = model.client else { return }
        isProcessing = true
        errorMessage = nil
        defer { isProcessing = false }
        do {
            if model.shouldUseHackrouterForConversation {
                let rawTranscript = try await client.transcribe(audio: audio, language: language)
                let userText = rawTranscript.trimmingCharacters(in: .whitespacesAndNewlines)
                guard !userText.isEmpty else {
                    errorMessage = String(localized: "Couldn't hear any speech. Try recording again.")
                    return
                }
                let messages = HackrouterClient.conversationMessages(
                    history: model.conversationTurns,
                    newUserText: userText
                )
                let systemPrompt = HackrouterClient.systemPrompt(
                    base: model.hackrouterSystemPrompt,
                    language: language
                )
                let reply = try await model.hackrouterClient.chat(
                    model: model.hackrouterModelID,
                    messages: messages,
                    systemPrompt: systemPrompt
                )

                var replyAudio: Data?
                do {
                    if let voice = selectedVoice {
                        replyAudio = try await client.generate(
                            text: reply.text,
                            voiceID: voice.id,
                            language: language.rawValue,
                            options: client.backend == .voiceStudio ? model.currentGenerationOptions : nil
                        )
                        if client.backend == .voiceStudio {
                            model.noteTakeGenerated()
                        }
                    } else if client.backend == .integrated {
                        replyAudio = try await client.synthesizeDefault(text: reply.text, language: language)
                    }
                } catch {
                    // Keep the LLM reply even if speech synthesis fails.
                    errorMessage = error.localizedDescription
                }

                let turn = ConversationTurn(
                    userText: userText,
                    botText: reply.text,
                    intent: reply.model,
                    audio: replyAudio
                )
                model.conversationTurns.insert(turn, at: 0)
                if let replyAudio {
                    try? model.player.play(replyAudio, id: "conv:\(turn.id.uuidString)")
                }
            } else if client.backend == .integrated {
                let reply = try await client.conversation(audio: audio, language: language)
                var replyAudio: Data?
                if let voice = selectedVoice {
                    replyAudio = try? await client.generate(text: reply.botResponse, voiceID: voice.id, language: language.rawValue)
                } else {
                    replyAudio = try? await client.synthesizeDefault(text: reply.botResponse, language: language)
                }
                let turn = ConversationTurn(
                    userText: reply.userInput,
                    botText: reply.botResponse,
                    intent: reply.intent,
                    audio: replyAudio
                )
                model.conversationTurns.insert(turn, at: 0)
                if let replyAudio {
                    try? model.player.play(replyAudio, id: "conv:\(turn.id.uuidString)")
                }
            } else {
                let userText = try await client.transcribe(audio: audio, language: language)
                var replyAudio: Data?
                if let voice = selectedVoice {
                    replyAudio = try await client.generate(
                        text: userText,
                        voiceID: voice.id,
                        language: language.rawValue,
                        options: model.currentGenerationOptions
                    )
                    model.noteTakeGenerated()
                }
                let turn = ConversationTurn(userText: userText, botText: userText, audio: replyAudio)
                model.conversationTurns.insert(turn, at: 0)
                if let replyAudio {
                    try? model.player.play(replyAudio, id: "conv:\(turn.id.uuidString)")
                }
            }
        } catch {
            errorMessage = error.localizedDescription
        }
    }
}

// MARK: - Vocal Cleaner (Demucs)

struct CleanAudioView: View {
    private static let maximumBytes = 25_000_000
    private static let rawPlayerID = "clean:raw"
    private static let cleanPlayerID = "clean:cleaned"

    @Environment(AppModel.self) private var model
    @State private var recorder = Recorder()
    @State private var rawAudio: Data?
    @State private var rawExtension = "wav"
    @State private var fileName: String?
    @State private var cleanedAudio: Data?
    @State private var cleanedURL: URL?
    @State private var isCleaning = false
    @State private var importing = false
    @State private var exporting = false
    @State private var errorMessage: String?

    var body: some View {
        Form {
            Section("Source audio") {
                RecordButton(recorder: recorder)
                    .disabled(isCleaning)
                Button("Choose an audio file", systemImage: "folder") {
                    importing = true
                }
                .disabled(recorder.isRecording || isCleaning)

                if let fileName {
                    Text(fileName)
                        .font(.caption)
                        .foregroundStyle(.secondary)
                }

                if let rawAudio, !recorder.isRecording {
                    AudioPlayerBar(id: Self.rawPlayerID, data: rawAudio, player: model.player) {
                        errorMessage = $0
                    }
                    Button {
                        Task { await clean(rawAudio) }
                    } label: {
                        if isCleaning {
                            HStack {
                                ProgressView()
                                Text("Cleaning vocals…")
                                    .foregroundStyle(.secondary)
                            }
                        } else {
                            Label("Clean audio", systemImage: "sparkles")
                        }
                    }
                    .disabled(isCleaning)
                }

                ErrorText(message: errorMessage ?? recorder.errorMessage)
            }

            if let cleanedAudio, let cleanedURL {
                Section("Cleaned result") {
                    AudioPlayerBar(id: Self.cleanPlayerID, data: cleanedAudio, player: model.player) {
                        errorMessage = $0
                    }
                    ShareLink("Share", item: cleanedURL)
                    Button("Save to Files", systemImage: "square.and.arrow.down") {
                        exporting = true
                    }
                }
            }
        }
        .navigationTitle("Vocal cleaner")
        .inlineNavigationTitle()
        .onChange(of: recorder.recording) { _, audio in
            if let audio {
                rawAudio = audio
                rawExtension = "wav"
                fileName = nil
                cleanedAudio = nil
                cleanedURL = nil
            }
        }
        .onDisappear { recorder.stop() }
        .fileImporter(isPresented: $importing, allowedContentTypes: [.audio]) { loadFile($0) }
        .fileExporter(
            isPresented: $exporting,
            document: cleanedAudio.map { WAVDocument(data: $0) },
            contentType: .wav,
            defaultFilename: "AyyGit-Clean.wav"
        ) { result in
            if case .failure(let error) = result {
                errorMessage = error.localizedDescription
            }
        }
    }

    private func loadFile(_ result: Result<URL, any Error>) {
        do {
            let url = try result.get()
            let scoped = url.startAccessingSecurityScopedResource()
            defer { if scoped { url.stopAccessingSecurityScopedResource() } }
            let size = try url.resourceValues(forKeys: [.fileSizeKey]).fileSize ?? 0
            guard size <= Self.maximumBytes else {
                errorMessage = String(localized: "That file is too large. Choose a short clip.")
                return
            }
            rawAudio = try Data(contentsOf: url)
            rawExtension = url.pathExtension.isEmpty ? "wav" : url.pathExtension
            fileName = url.lastPathComponent
            cleanedAudio = nil
            cleanedURL = nil
            errorMessage = nil
        } catch {
            errorMessage = error.localizedDescription
        }
    }

    private func clean(_ audio: Data) async {
        guard let client = model.client else { return }
        isCleaning = true
        errorMessage = nil
        defer { isCleaning = false }
        do {
            let result = try await client.cleanAudio(audio: audio, fileExtension: rawExtension)
            let url = URL.temporaryDirectory.appending(path: "AyyGit-Clean.wav")
            try result.write(to: url, options: .atomic)
            cleanedAudio = result
            cleanedURL = url
            try? model.player.play(result, id: Self.cleanPlayerID)
        } catch {
            errorMessage = error.localizedDescription
        }
    }
}

// MARK: - Pronunciation Dictionary

struct PronunciationView: View {
    @Environment(AppModel.self) private var model
    @State private var entries: [PronunciationEntry] = []
    @State private var isLoading = false
    @State private var errorMessage: String?
    @State private var adding = false
    @State private var term = ""
    @State private var replacement = ""
    @State private var ruleType = PronunciationEntry.RuleType.respelling
    @State private var language = SpeechLanguage.auto

    var body: some View {
        List {
            ErrorText(message: errorMessage)
            ForEach(entries) { entry in
                HStack {
                    VStack(alignment: .leading, spacing: 3) {
                        HStack(spacing: 6) {
                            Text(entry.term)
                                .fontWeight(.medium)
                            Image(systemName: "arrow.right")
                                .font(.caption2)
                                .foregroundStyle(.secondary)
                            Text(entry.replacement)
                                .foregroundStyle(.tint)
                        }
                        HStack(spacing: 6) {
                            Text(entry.type.uppercased())
                            Text(verbatim: "•")
                            Text(SpeechLanguage.fromServerCode(entry.language)?.title ?? entry.language)
                        }
                        .font(.caption2)
                        .foregroundStyle(.secondary)
                    }
                    Spacer()
                    Toggle("", isOn: Binding(
                        get: { entry.enabled },
                        set: { newValue in Task { await setEnabled(entry, newValue) } }
                    ))
                    .labelsHidden()
                }
                .swipeActions(edge: .trailing) {
                    Button("Delete", systemImage: "trash", role: .destructive) {
                        Task { await delete(entry) }
                    }
                }
            }
        }
        .overlay {
            if !isLoading, entries.isEmpty, errorMessage == nil {
                ContentUnavailableView(
                    "No pronunciation rules",
                    systemImage: "character.book.closed",
                    description: Text("Add custom spellings or IPA rules so AyyGit pronounces names your way.")
                )
            }
        }
        .navigationTitle("Pronunciation dictionary")
        .inlineNavigationTitle()
        .toolbar {
            ToolbarItem(placement: .primaryAction) {
                Button("Add rule", systemImage: "plus") { adding = true }
            }
        }
        .refreshable { await load() }
        .task { await load() }
        .sheet(isPresented: $adding) {
            NavigationStack {
                Form {
                    Section {
                        TextField("Word or phrase", text: $term)
                        TextField("Pronunciation (respelling, IPA, or CMU)", text: $replacement)
                        Picker("Type", selection: $ruleType) {
                            ForEach(PronunciationEntry.RuleType.allCases) { type in
                                Text(type.title).tag(type)
                            }
                        }
                        Picker("Language", selection: $language) {
                            ForEach(SpeechLanguage.allCases) { Text($0.title).tag($0) }
                        }
                    } footer: {
                        Text("Example: map “AyyGit” to “Eye Git” as a respelling rule.")
                    }
                }
                .navigationTitle("New rule")
                .inlineNavigationTitle()
                .toolbar {
                    ToolbarItem(placement: .cancellationAction) {
                        Button("Cancel") { adding = false }
                    }
                    ToolbarItem(placement: .confirmationAction) {
                        Button("Save") { Task { await addRule() } }
                            .disabled(term.trimmingCharacters(in: .whitespaces).isEmpty)
                    }
                }
            }
        }
    }

    private func load() async {
        guard let client = model.client else { return }
        isLoading = true
        defer { isLoading = false }
        do {
            entries = try await client.pronunciationEntries()
            errorMessage = nil
        } catch {
            errorMessage = error.localizedDescription
        }
    }

    private func addRule() async {
        guard let client = model.client else { return }
        let entry = PronunciationEntry(
            term: term.trimmingCharacters(in: .whitespacesAndNewlines),
            replacement: replacement.trimmingCharacters(in: .whitespacesAndNewlines),
            type: ruleType.rawValue,
            language: language.pronunciationScope,
            enabled: true
        )
        do {
            let created = try await client.createPronunciation(entry)
            entries.append(created)
            term = ""
            replacement = ""
            adding = false
            errorMessage = nil
        } catch {
            errorMessage = error.localizedDescription
        }
    }

    private func setEnabled(_ entry: PronunciationEntry, _ enabled: Bool) async {
        guard let client = model.client else { return }
        do {
            try await client.updatePronunciation(id: entry.id, enabled: enabled)
            if let idx = entries.firstIndex(where: { $0.id == entry.id }) {
                entries[idx].enabled = enabled
            }
            errorMessage = nil
        } catch {
            errorMessage = error.localizedDescription
        }
    }

    private func delete(_ entry: PronunciationEntry) async {
        guard let client = model.client else { return }
        do {
            try await client.deletePronunciation(id: entry.id)
            entries.removeAll { $0.id == entry.id }
            errorMessage = nil
        } catch {
            errorMessage = error.localizedDescription
        }
    }
}

// MARK: - Watermark Inspector (AudioSeal)

struct WatermarkView: View {
    private static let maximumBytes = 25_000_000

    @Environment(AppModel.self) private var model
    @State private var recorder = Recorder()
    @State private var result: WatermarkResult?
    @State private var isChecking = false
    @State private var importing = false
    @State private var fileName: String?
    @State private var errorMessage: String?

    var body: some View {
        Form {
            Section("Audio to inspect") {
                RecordButton(recorder: recorder)
                    .disabled(isChecking)
                Button("Choose an audio file", systemImage: "folder") {
                    importing = true
                }
                .disabled(recorder.isRecording || isChecking)
                if let fileName {
                    Text(fileName)
                        .font(.caption)
                        .foregroundStyle(.secondary)
                }
                if isChecking {
                    HStack {
                        ProgressView()
                        Text("Inspecting audio…")
                            .foregroundStyle(.secondary)
                    }
                }
                ErrorText(message: errorMessage ?? recorder.errorMessage)
            }

            if let result {
                Section("Detection result") {
                    HStack {
                        Image(systemName: result.isWatermarked ? "checkmark.seal.fill" : "seal")
                            .font(.title2)
                            .foregroundStyle(result.isWatermarked ? .green : .secondary)
                        VStack(alignment: .leading, spacing: 2) {
                            Text(result.isWatermarked ? "Watermark detected" : "No watermark found")
                                .font(.headline)
                            if let source = result.source, !source.isEmpty {
                                Text(source)
                                    .font(.caption)
                                    .foregroundStyle(.secondary)
                            }
                        }
                    }

                    LabeledContent("Confidence") {
                        Text(result.confidence, format: .percent.precision(.fractionLength(1)))
                            .monospacedDigit()
                    }
                    ProgressView(value: min(max(result.confidence, 0), 1))
                        .tint(result.isWatermarked ? .green : .secondary)
                }
            }
        }
        .navigationTitle("Watermark inspector")
        .inlineNavigationTitle()
        .onChange(of: recorder.recording) { _, audio in
            if let audio {
                fileName = nil
                Task { await inspect(audio, ext: "wav") }
            }
        }
        .onDisappear { recorder.stop() }
        .fileImporter(isPresented: $importing, allowedContentTypes: [.audio]) { loadFile($0) }
    }

    private func loadFile(_ result: Result<URL, any Error>) {
        do {
            let url = try result.get()
            let scoped = url.startAccessingSecurityScopedResource()
            defer { if scoped { url.stopAccessingSecurityScopedResource() } }
            let size = try url.resourceValues(forKeys: [.fileSizeKey]).fileSize ?? 0
            guard size <= Self.maximumBytes else {
                errorMessage = String(localized: "That file is too large. Choose a short clip.")
                return
            }
            let data = try Data(contentsOf: url)
            fileName = url.lastPathComponent
            Task { await inspect(data, ext: url.pathExtension.isEmpty ? "wav" : url.pathExtension) }
        } catch {
            errorMessage = error.localizedDescription
        }
    }

    private func inspect(_ data: Data, ext: String) async {
        guard let client = model.client else { return }
        isChecking = true
        errorMessage = nil
        defer { isChecking = false }
        do {
            result = try await client.detectWatermark(audio: data, fileExtension: ext)
        } catch {
            errorMessage = error.localizedDescription
        }
    }
}

// MARK: - Server Monitor

struct ServerMonitorView: View {
    @Environment(AppModel.self) private var model
    @State private var sysInfo: ServerSysInfo?
    @State private var integratedStats: IntegratedStats?
    @State private var isLoading = false
    @State private var isFlushing = false
    @State private var statusMessage: String?
    @State private var errorMessage: String?

    var body: some View {
        Form {
            Section("Connection") {
                LabeledContent("Server", value: model.connectedHost ?? "—")
                LabeledContent("Mode", value: model.backend.title)
                LabeledContent("Voices", value: "\(model.voices.count)")
            }

            if let sysInfo {
                Section("Resources") {
                    LabeledContent("CPU") {
                        Text("\(Int(sysInfo.cpu))%")
                            .monospacedDigit()
                    }
                    ProgressView(value: min(max(sysInfo.cpu / 100.0, 0), 1))

                    LabeledContent("RAM") {
                        Text(String(format: "%.1f / %.1f GB", sysInfo.ram, sysInfo.totalRAM))
                            .monospacedDigit()
                    }
                    if sysInfo.totalRAM > 0 {
                        ProgressView(value: min(max(sysInfo.ram / sysInfo.totalRAM, 0), 1))
                    }

                    LabeledContent("VRAM") {
                        Text(String(format: "%.2f GB", sysInfo.vram))
                            .monospacedDigit()
                    }
                    LabeledContent("GPU") {
                        Text(sysInfo.gpuActive ? "Active" : "Idle")
                            .foregroundStyle(sysInfo.gpuActive ? .green : .secondary)
                    }
                }

                Section("Maintenance") {
                    Button("Flush memory", systemImage: "memorychip") {
                        Task { await flush(unload: false) }
                    }
                    .disabled(isFlushing)

                    Button("Unload models from memory", systemImage: "eject", role: .destructive) {
                        Task { await flush(unload: true) }
                    }
                    .disabled(isFlushing)

                    if let statusMessage {
                        Text(statusMessage)
                            .font(.caption)
                            .foregroundStyle(.secondary)
                    }
                }
            }

            if let stats = integratedStats {
                Section("Engine status") {
                    LabeledContent("Models loaded", value: stats.modelsLoaded ? "Yes" : "No")
                    if let mode = stats.qualityMode {
                        LabeledContent("Quality mode", value: mode)
                    }
                    if let sr = stats.sampleRate {
                        LabeledContent("Sample rate", value: "\(sr) Hz")
                    }
                }
            }

            Section {
                ErrorText(message: errorMessage)
                Button("Disconnect", systemImage: "rectangle.portrait.and.arrow.right", role: .destructive) {
                    model.disconnect()
                }
            }
        }
        .navigationTitle("Server monitor")
        .inlineNavigationTitle()
        .toolbar {
            ToolbarItem(placement: .primaryAction) {
                Button("Refresh", systemImage: "arrow.clockwise") {
                    Task { await load() }
                }
                .disabled(isLoading)
            }
        }
        .task { await load() }
    }

    private func load() async {
        guard let client = model.client else { return }
        isLoading = true
        defer { isLoading = false }
        do {
            switch client.backend {
            case .voiceStudio:
                sysInfo = try await client.sysInfo()
            case .integrated:
                integratedStats = try await client.integratedStats()
            }
            errorMessage = nil
        } catch {
            errorMessage = error.localizedDescription
        }
    }

    private func flush(unload: Bool) async {
        guard let client = model.client else { return }
        isFlushing = true
        defer { isFlushing = false }
        do {
            try await client.flushMemory(unloadModel: unload)
            statusMessage = unload
                ? String(localized: "Models unloaded and memory freed.")
                : String(localized: "Server caches flushed.")
            await load()
        } catch {
            errorMessage = error.localizedDescription
        }
    }
}
