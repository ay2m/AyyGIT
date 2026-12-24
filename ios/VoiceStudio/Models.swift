import Foundation

/// A voice saved on the server (a "profile" in VoiceStudio's API).
struct Voice: Codable, Identifiable, Equatable, Hashable, Sendable {
    let id: String
    let name: String
    let language: String?
    let kind: String?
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

/// Traits for a voice that is invented instead of recorded. Values are the server's own words.
struct VoiceDesign: Equatable, Sendable {
    static let auto = "Auto"
    static let genders = [auto, "female", "male"]
    static let ages = [auto, "child", "teenager", "young adult", "middle-aged", "elderly"]
    static let pitches = [auto, "very low pitch", "low pitch", "moderate pitch", "high pitch", "very high pitch"]
    static let styles = [auto, "whisper"]
    static let accents = [auto, "american accent", "british accent", "australian accent", "canadian accent", "indian accent"]

    var gender = auto
    var age = auto
    var pitch = auto
    var style = auto
    var accent = auto

    var isEmpty: Bool { instruct.isEmpty }
    var instruct: String { [gender, age, pitch, style, accent].filter { $0 != Self.auto }.joined(separator: ", ") }
    var states: [String: String] {
        ["Gender": gender, "Age": age, "Pitch": pitch, "Style": style, "EnglishAccent": accent, "ChineseDialect": Self.auto]
    }
}
