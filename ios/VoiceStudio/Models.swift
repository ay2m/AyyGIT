import Foundation

/// Top-level tabs in AyyGit.
enum AppTab: String, CaseIterable, Hashable, Sendable {
    case voices
    case speak
    case history
    case dictate
    case studio
}

/// Which backend server the app is talking to.
enum ServerBackend: String, CaseIterable, Identifiable, Codable, Sendable {
    case voiceStudio
    case integrated

    var id: String { rawValue }

    var title: String {
        switch self {
        case .voiceStudio: String(localized: "VoiceStudio Server")
        case .integrated: String(localized: "Integrated AI Server")
        }
    }

    var shortTitle: String {
        switch self {
        case .voiceStudio: "VoiceStudio"
        case .integrated: "Integrated"
        }
    }

    var defaultPort: Int {
        switch self {
        case .voiceStudio: 3901
        case .integrated: 8000
        }
    }
}

/// Connection preference in ConnectView (auto-detect or force a specific backend).
enum BackendPreference: String, CaseIterable, Identifiable, Sendable {
    case auto
    case voiceStudio
    case integrated

    var id: String { rawValue }

    var title: String {
        switch self {
        case .auto: String(localized: "Automatic")
        case .voiceStudio: String(localized: "VoiceStudio (:3901)")
        case .integrated: String(localized: "Integrated (:8000)")
        }
    }
}

/// A voice saved on either server (a "profile" in VoiceStudio or a "voice model" in Integrated).
struct Voice: Codable, Identifiable, Equatable, Hashable, Sendable {
    let id: String
    let name: String
    let language: String?
    let kind: String?
    let description: String?
    let qualityScore: Double?
    let duration: Double?

    init(
        id: String,
        name: String,
        language: String?,
        kind: String?,
        description: String? = nil,
        qualityScore: Double? = nil,
        duration: Double? = nil
    ) {
        self.id = id
        self.name = name
        self.language = language
        self.kind = kind
        self.description = description
        self.qualityScore = qualityScore
        self.duration = duration
    }

    private enum CodingKeys: String, CodingKey {
        case id, name, language, kind, description, duration
        case qualityScore = "quality_score"
        case voiceType = "voice_type"
    }

    init(from decoder: Decoder) throws {
        let values = try decoder.container(keyedBy: CodingKeys.self)
        id = try values.decode(String.self, forKey: .id)
        name = try values.decode(String.self, forKey: .name)
        language = try values.decodeIfPresent(String.self, forKey: .language)
        kind = try values.decodeIfPresent(String.self, forKey: .kind)
            ?? values.decodeIfPresent(String.self, forKey: .voiceType)
        description = try values.decodeIfPresent(String.self, forKey: .description)
        qualityScore = try values.decodeIfPresent(Double.self, forKey: .qualityScore)
        duration = try values.decodeIfPresent(Double.self, forKey: .duration)
    }

    func encode(to encoder: Encoder) throws {
        var container = encoder.container(keyedBy: CodingKeys.self)
        try container.encode(id, forKey: .id)
        try container.encode(name, forKey: .name)
        try container.encodeIfPresent(language, forKey: .language)
        try container.encodeIfPresent(kind, forKey: .kind)
        try container.encodeIfPresent(description, forKey: .description)
        try container.encodeIfPresent(qualityScore, forKey: .qualityScore)
        try container.encodeIfPresent(duration, forKey: .duration)
    }

    var isDesigned: Bool { kind?.lowercased() == "design" }
    var isMerged: Bool { kind?.lowercased() == "merged" }

    var kindTitle: String {
        if isDesigned { return String(localized: "Designed") }
        if isMerged { return String(localized: "Merged") }
        return String(localized: "Cloned")
    }

    var kindSymbol: String {
        if isDesigned { return "slider.horizontal.3" }
        if isMerged { return "arrow.triangle.merge" }
        return "waveform"
    }

    var displayLanguage: String? {
        guard let language, !language.isEmpty else { return nil }
        return SpeechLanguage.fromServerCode(language)?.title ?? language
    }
}

/// The languages AyyGit offers across both servers.
enum SpeechLanguage: String, CaseIterable, Identifiable, Sendable {
    case auto = "Auto"
    case arabic = "Arabic"
    case english = "English"
    case french = "French"
    case spanish = "Spanish"

    var id: String { rawValue }

    /// Short ISO code used by VoiceStudio-Integrated and pronunciation rules.
    var isoCode: String {
        switch self {
        case .auto: "ar"
        case .arabic: "ar"
        case .english: "en"
        case .french: "fr"
        case .spanish: "es"
        }
    }

    var pronunciationScope: String {
        switch self {
        case .auto: "*"
        case .arabic: "ar"
        case .english: "en"
        case .french: "fr"
        case .spanish: "es"
        }
    }

    var title: String {
        switch self {
        case .auto: String(localized: "Automatic")
        case .arabic: String(localized: "Arabic")
        case .english: String(localized: "English")
        case .french: String(localized: "French")
        case .spanish: String(localized: "Spanish")
        }
    }

    static func fromServerCode(_ code: String) -> SpeechLanguage? {
        if let exact = SpeechLanguage(rawValue: code) { return exact }
        switch code.trimmingCharacters(in: .whitespacesAndNewlines).lowercased() {
        case "ar", "arabic": return .arabic
        case "en", "english": return .english
        case "fr", "french": return .french
        case "es", "spanish": return .spanish
        case "auto", "*": return .auto
        default: return nil
        }
    }

    /// A natural 8–12 second reading prompt to help record a clean reference voice.
    var samplePrompt: String {
        switch self {
        case .arabic:
            "مرحباً، هذا تسجيل تجريبي لصوتي بوضوح وهدوء. أقرأ هذه الجمل بنبرة طبيعية ومتوازنة حتى يتمكن التطبيق من التقاط تفاصيل الصوت بدقة."
        case .french:
            "Bonjour, ceci est un échantillon clair de ma voix naturelle. Je lis ces phrases à un rythme calme et régulier dans une pièce silencieuse."
        case .spanish:
            "Hola, esta es una muestra clara de mi voz natural. Leo estas frases a un ritmo tranquilo y constante en una habitación silenciosa."
        case .english, .auto:
            "Hello, this is a clear sample of my natural speaking voice. I am reading these sentences at a relaxed, steady pace in a quiet room."
        }
    }
}

/// Studio controls passed to `/generate`.
struct GenerationOptions: Equatable, Sendable {
    var speed: Double = 1.0
    var effectPreset: String = "broadcast"
    var denoise: Bool = true
    var postprocess: Bool = true
    var pronounce: Bool = true
    var numSteps: Int = 16
    var instruct: String = ""
    var seed: Int? = nil
}

/// DSP mastering preset returned by `/engines/effects/presets`.
struct EffectPreset: Codable, Identifiable, Equatable, Hashable, Sendable {
    let id: String
    let label: String
    let icon: String?
    let description: String?

    static let defaults: [EffectPreset] = [
        EffectPreset(id: "broadcast", label: "Broadcast", icon: "📻", description: "Warm, compressed, radio-ready."),
        EffectPreset(id: "podcast", label: "Podcast", icon: "🎙️", description: "Close-mic, intimate, punchy."),
        EffectPreset(id: "cinematic", label: "Cinematic", icon: "🎬", description: "Spacious subtle reverb and polish."),
        EffectPreset(id: "warm", label: "Warm", icon: "☀️", description: "Cozy boosted low-mids."),
        EffectPreset(id: "raw", label: "Raw", icon: "🔇", description: "Unprocessed engine output."),
    ]
}

/// One earlier generation kept by the server.
struct Take: Decodable, Identifiable, Equatable, Sendable {
    let id: String
    let text: String?
    let profileID: String?
    let audioPath: String?
    let createdAt: Double?
    var isStarred: Bool

    init(id: String, text: String?, profileID: String?, audioPath: String?, createdAt: Double?, isStarred: Bool) {
        (self.id, self.text, self.profileID) = (id, text, profileID)
        (self.audioPath, self.createdAt, self.isStarred) = (audioPath, createdAt, isStarred)
    }

    private enum CodingKeys: String, CodingKey {
        case id, text, starred, profileID = "profile_id", audioPath = "audio_path", createdAt = "created_at"
    }

    init(from decoder: Decoder) throws {
        let values = try decoder.container(keyedBy: CodingKeys.self)
        id = try values.decode(String.self, forKey: .id)
        text = try values.decodeIfPresent(String.self, forKey: .text)
        profileID = try values.decodeIfPresent(String.self, forKey: .profileID)
        audioPath = try values.decodeIfPresent(String.self, forKey: .audioPath)
        createdAt = try values.decodeIfPresent(Double.self, forKey: .createdAt)
        // SQLite has no booleans: the server sends 0 or 1.
        isStarred = (try values.decodeIfPresent(Int.self, forKey: .starred) ?? 0) != 0
    }
}

/// A saved local dictation transcript.
struct DictationEntry: Codable, Identifiable, Equatable, Sendable {
    let id: UUID
    let text: String
    let createdAt: Date

    init(id: UUID = UUID(), text: String, createdAt: Date = Date()) {
        self.id = id
        self.text = text
        self.createdAt = createdAt
    }
}

/// An entry in VoiceStudio's built-in archetype voice gallery.
struct Archetype: Decodable, Identifiable, Equatable, Hashable, Sendable {
    let id: String
    let name: String
    let icon: String?
    let instruct: String?
    let language: String?
    let useCase: String?
    let featured: Bool?

    private enum CodingKeys: String, CodingKey {
        case id, name, icon, instruct, language, featured
        case useCase = "use_case"
    }
}

/// Response from `/design/describe` turning natural language into structured voice traits.
struct DescribedVoice: Decodable, Equatable, Sendable {
    let attrs: [String: String]
    let instruct: String
    let unmatched: [String]?
}

/// Custom pronunciation rule stored on the server (`/pronunciation`).
struct PronunciationEntry: Codable, Identifiable, Equatable, Sendable {
    enum RuleType: String, CaseIterable, Identifiable, Codable, Sendable {
        case respelling
        case ipa
        case cmu

        var id: String { rawValue }

        var title: String {
            switch self {
            case .respelling: String(localized: "Respelling")
            case .ipa: "IPA"
            case .cmu: "CMU"
            }
        }
    }

    let id: String
    var term: String
    var replacement: String
    var type: String
    var language: String
    var enabled: Bool

    init(id: String = "", term: String, replacement: String, type: String = "respelling", language: String = "*", enabled: Bool = true) {
        self.id = id
        self.term = term
        self.replacement = replacement
        self.type = type
        self.language = language
        self.enabled = enabled
    }

    private enum CodingKeys: String, CodingKey {
        case id, term, replacement, type, language, enabled
    }

    init(from decoder: Decoder) throws {
        let values = try decoder.container(keyedBy: CodingKeys.self)
        id = try values.decodeIfPresent(String.self, forKey: .id) ?? UUID().uuidString
        term = try values.decode(String.self, forKey: .term)
        replacement = try values.decodeIfPresent(String.self, forKey: .replacement) ?? ""
        type = try values.decodeIfPresent(String.self, forKey: .type) ?? "respelling"
        language = try values.decodeIfPresent(String.self, forKey: .language) ?? "*"
        if let boolVal = try? values.decode(Bool.self, forKey: .enabled) {
            enabled = boolVal
        } else {
            enabled = ((try? values.decode(Int.self, forKey: .enabled)) ?? 1) != 0
        }
    }
}

/// AudioSeal watermark analysis result (`/watermark/detect`).
struct WatermarkResult: Decodable, Equatable, Sendable {
    let isWatermarked: Bool
    let confidence: Double
    let isOmniVoice: Bool
    let source: String?
    let messageBits: String?
    let error: String?

    private enum CodingKeys: String, CodingKey {
        case confidence, source, error
        case isWatermarked = "is_watermarked"
        case isOmniVoice = "is_omnivoice"
        case messageBits = "message_bits"
    }
}

/// Live server resource snapshot (`/sysinfo`).
struct ServerSysInfo: Decodable, Equatable, Sendable {
    let cpu: Double
    let ram: Double
    let totalRAM: Double
    let vram: Double
    let gpuActive: Bool

    private enum CodingKeys: String, CodingKey {
        case cpu, ram, vram
        case totalRAM = "total_ram"
        case gpuActive = "gpu_active"
    }
}

/// Integrated server stats snapshot (`/stats`).
struct IntegratedStats: Decodable, Equatable, Sendable {
    let modelsLoaded: Bool
    let qualityMode: String?
    let sampleRate: Int?
    let supportedLanguages: Int?

    private enum CodingKeys: String, CodingKey {
        case modelsLoaded = "models_loaded"
        case qualityMode = "quality_mode"
        case sampleRate = "sample_rate"
        case supportedLanguages = "supported_languages"
    }
}

/// Integrated server `/conversation` response.
struct ConversationReply: Decodable, Equatable, Sendable {
    let userInput: String
    let intent: String?
    let botResponse: String
    let duration: Double?

    private enum CodingKeys: String, CodingKey {
        case intent, duration
        case userInput = "user_input"
        case botResponse = "bot_response"
    }
}

/// One exchange in the AI Voice Conversation screen.
struct ConversationTurn: Identifiable, Equatable, Sendable {
    let id: UUID
    let userText: String
    let botText: String
    let intent: String?
    let audio: Data?
    let createdAt: Date

    init(
        id: UUID = UUID(),
        userText: String,
        botText: String,
        intent: String? = nil,
        audio: Data? = nil,
        createdAt: Date = Date()
    ) {
        self.id = id
        self.userText = userText
        self.botText = botText
        self.intent = intent
        self.audio = audio
        self.createdAt = createdAt
    }
}

/// Traits for a voice that is invented instead of recorded. Values are the server's own words.
struct VoiceDesign: Equatable, Sendable {
    struct Preset: Identifiable, Equatable, Sendable {
        let id: String
        let title: String
        let symbol: String
        let design: VoiceDesign
    }

    static let auto = "Auto"
    static let genders = [auto, "female", "male"]
    static let ages = [auto, "child", "teenager", "young adult", "middle-aged", "elderly"]
    static let pitches = [auto, "very low pitch", "low pitch", "moderate pitch", "high pitch", "very high pitch"]
    static let styles = [auto, "whisper"]
    static let accents = [auto, "american accent", "british accent", "australian accent", "canadian accent", "indian accent"]

    static var presets: [Preset] {
        [
            Preset(
                id: "narrator",
                title: String(localized: "Warm Narrator"),
                symbol: "book.closed",
                design: VoiceDesign(gender: "male", age: "middle-aged", pitch: "low pitch", style: auto, accent: "british accent")
            ),
            Preset(
                id: "bright",
                title: String(localized: "Bright Host"),
                symbol: "sparkles",
                design: VoiceDesign(gender: "female", age: "young adult", pitch: "moderate pitch", style: auto, accent: "american accent")
            ),
            Preset(
                id: "whisper",
                title: String(localized: "Soft Whisper"),
                symbol: "wind",
                design: VoiceDesign(gender: "female", age: "young adult", pitch: "moderate pitch", style: "whisper", accent: auto)
            ),
            Preset(
                id: "deep",
                title: String(localized: "Deep Storyteller"),
                symbol: "theatermasks",
                design: VoiceDesign(gender: "male", age: "elderly", pitch: "very low pitch", style: auto, accent: auto)
            ),
        ]
    }

    var gender = auto
    var age = auto
    var pitch = auto
    var style = auto
    var accent = auto

    var selectedTraits: [String] {
        [gender, age, pitch, style, accent].filter { $0 != Self.auto }
    }

    var isEmpty: Bool { instruct.isEmpty }
    var instruct: String { selectedTraits.joined(separator: ", ") }
    var states: [String: String] {
        ["Gender": gender, "Age": age, "Pitch": pitch, "Style": style, "EnglishAccent": accent, "ChineseDialect": Self.auto]
    }

    mutating func apply(described: DescribedVoice) {
        if let value = described.attrs["Gender"], Self.genders.contains(value) { gender = value }
        if let value = described.attrs["Age"], Self.ages.contains(value) { age = value }
        if let value = described.attrs["Pitch"], Self.pitches.contains(value) { pitch = value }
        if let value = described.attrs["Style"], Self.styles.contains(value) { style = value }
        if let value = described.attrs["EnglishAccent"], Self.accents.contains(value) { accent = value }
    }

    static func random() -> VoiceDesign {
        let nonAuto: ([String]) -> String = { list in
            list.dropFirst().randomElement() ?? Self.auto
        }
        return VoiceDesign(
            gender: nonAuto(genders),
            age: nonAuto(ages),
            pitch: nonAuto(pitches),
            style: Bool.random() ? auto : nonAuto(styles),
            accent: Bool.random() ? auto : nonAuto(accents)
        )
    }
}
