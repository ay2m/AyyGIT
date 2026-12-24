import Foundation

/// Top-level tabs in the app.
enum AppTab: String, CaseIterable, Hashable, Sendable {
    case voices
    case speak
    case history
    case dictate
}

/// A voice saved on the server (a "profile" in VoiceStudio's API).
struct Voice: Codable, Identifiable, Equatable, Hashable, Sendable {
    let id: String
    let name: String
    let language: String?
    let kind: String?

    var isDesigned: Bool { kind?.lowercased() == "design" }

    var kindTitle: String {
        isDesigned ? String(localized: "Designed") : String(localized: "Cloned")
    }

    var kindSymbol: String {
        isDesigned ? "slider.horizontal.3" : "waveform"
    }
}

/// The languages the app offers. The raw value is what the server expects.
enum SpeechLanguage: String, CaseIterable, Identifiable, Sendable {
    case auto = "Auto"
    case arabic = "Arabic"
    case english = "English"

    var id: String { rawValue }

    var title: String {
        switch self {
        case .auto: String(localized: "Automatic")
        case .arabic: String(localized: "Arabic")
        case .english: String(localized: "English")
        }
    }

    /// A natural 8–12 second reading prompt to help record a clean reference voice.
    var samplePrompt: String {
        switch self {
        case .arabic:
            "مرحباً، هذا تسجيل تجريبي لصوتي بوضوح وهدوء. أقرأ هذه الجمل بنبرة طبيعية ومتوازنة حتى يتمكن التطبيق من التقاط تفاصيل الصوت بدقة."
        case .english, .auto:
            "Hello, this is a clear sample of my natural speaking voice. I am reading these sentences at a relaxed, steady pace in a quiet room."
        }
    }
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
