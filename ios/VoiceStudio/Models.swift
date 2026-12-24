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
