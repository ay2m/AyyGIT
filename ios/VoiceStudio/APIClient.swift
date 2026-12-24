import Foundation

enum APIError: LocalizedError, Equatable {
    case badAddress
    case wrongPIN
    case server(Int, String?)
    case badResponse

    var errorDescription: String? {
        switch self {
        case .badAddress: String(localized: "That server address isn't valid.")
        case .wrongPIN: String(localized: "Wrong PIN. Check the PIN shown on your computer.")
        case .server(let status, let detail):
            detail ?? String(localized: "The server returned error \(status).")
        case .badResponse: String(localized: "That address didn't answer like a VoiceStudio server.")
        }
    }
}

/// Talks to a VoiceStudio server over its REST API.
struct APIClient: Sendable {
    /// Parsed components of a pasted share link or server address.
    struct ShareLink: Equatable, Sendable {
        let address: String
        let pin: String?
    }

    /// VoiceStudio's "Share on your network" listens here unless configured otherwise.
    static let sharePort = 3901

    let baseURL: URL
    private let pin: String
    private let session: URLSession

    init(address: String, pin: String, session: URLSession = .shared) throws {
        guard let url = Self.baseURL(from: address) else { throw APIError.badAddress }
        self.baseURL = url
        self.pin = pin.asciiDigits.trimmingCharacters(in: .whitespacesAndNewlines)
        self.session = session
    }

    /// Accepts what people actually type: a bare IP, a host and port, or a pasted share link.
    static func baseURL(from address: String) -> URL? {
        var text = address.asciiDigits.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !text.isEmpty, !text.contains(where: \.isWhitespace) else { return nil }
        if !text.contains("://") { text = "http://" + text }
        guard var parts = URLComponents(string: text),
              let scheme = parts.scheme?.lowercased(), ["http", "https"].contains(scheme),
              let host = parts.host, !host.isEmpty
        else { return nil }
        if scheme == "http", parts.port == nil { parts.port = sharePort }
        parts.path = ""
        parts.query = nil
        parts.fragment = nil
        return parts.url
    }

    /// Extracts both the server address and optional `?pin=...` from a pasted share link.
    static func parseShareLink(_ input: String) -> ShareLink? {
        let trimmed = input.asciiDigits.trimmingCharacters(in: .whitespacesAndNewlines)
        guard let url = baseURL(from: trimmed) else { return nil }
        let candidate = trimmed.contains("://") ? trimmed : "http://" + trimmed
        let components = URLComponents(string: candidate)
        let rawPin = components?.queryItems?
            .first(where: { $0.name.lowercased() == "pin" })?
            .value?
            .asciiDigits
            .trimmingCharacters(in: .whitespacesAndNewlines)
        let pin = (rawPin?.isEmpty == false) ? rawPin : nil
        return ShareLink(address: url.absoluteString, pin: pin)
    }

    func voices() async throws -> [Voice] {
        try decode([Voice].self, from: await send(request("profiles")))
    }

    func voiceAudio(id: String) async throws -> Data {
        try await send(request("profiles/\(id)/audio"))
    }

    func createVoice(name: String, language: String, audio: Data, fileExtension: String = "wav") async throws {
        var form = MultipartForm()
        form.field("name", name)
        form.field("kind", "clone")
        form.field("language", language)
        form.file("ref_audio", filename: "voice.\(fileExtension.lowercased())", data: audio)
        _ = try await send(request("profiles", form: form))
    }

    func designVoice(name: String, language: String, design: VoiceDesign) async throws {
        var form = MultipartForm()
        form.field("name", name)
        form.field("kind", "design")
        form.field("language", language)
        form.field("instruct", design.instruct)
        form.field("vd_states", String(decoding: try JSONEncoder().encode(design.states), as: UTF8.self))
        _ = try await send(request("profiles", form: form))
    }

    func renameVoice(id: String, to name: String) async throws {
        _ = try await send(request("profiles/\(id)", method: "PUT", json: ["name": name]))
    }

    func deleteVoice(id: String) async throws {
        _ = try await send(request("profiles/\(id)", method: "DELETE"))
    }

    func history() async throws -> [Take] {
        try decode([Take].self, from: await send(request("history")))
    }

    func takeAudio(path: String) async throws -> Data {
        try await send(request("audio/\(path)"))
    }

    func setStarred(_ starred: Bool, takeID: String) async throws {
        _ = try await send(request("history/\(takeID)/starred", method: "PUT", json: ["starred": starred]))
    }

    func deleteTake(id: String) async throws {
        _ = try await send(request("history/\(id)", method: "DELETE"))
    }

    func generate(text: String, voiceID: String, language: String, speed: Double = 1) async throws -> Data {
        var form = MultipartForm()
        form.field("text", text)
        form.field("profile_id", voiceID)
        form.field("language", language)
        form.field("speed", String(format: "%.2f", speed))
        return try await send(request("generate", form: form))
    }

    func transcribe(audio: Data, fileExtension: String = "wav") async throws -> String {
        var form = MultipartForm()
        let ext = fileExtension.isEmpty ? "wav" : fileExtension.lowercased()
        form.file("audio", filename: "audio.\(ext)", data: audio)
        struct Transcript: Decodable { let text: String }
        return try decode(Transcript.self, from: await send(request("transcribe", form: form))).text
    }

    private func request(_ path: String, form: MultipartForm? = nil) -> URLRequest {
        var request = URLRequest(url: baseURL.appending(path: path))
        if !pin.isEmpty { request.setValue(pin, forHTTPHeaderField: "x-omnivoice-pin") }
        if let form {
            request.httpMethod = "POST"
            request.setValue(form.contentType, forHTTPHeaderField: "Content-Type")
            request.httpBody = form.body
            // The first generation loads the model, which can take minutes.
            request.timeoutInterval = 600
        } else {
            request.timeoutInterval = 30
        }
        return request
    }

    private func request(_ path: String, method: String, json: (any Encodable)? = nil) throws -> URLRequest {
        var request = request(path)
        request.httpMethod = method
        if let json {
            request.setValue("application/json", forHTTPHeaderField: "Content-Type")
            request.httpBody = try JSONEncoder().encode(json)
        }
        return request
    }

    private func send(_ request: URLRequest) async throws -> Data {
        let (data, response) = try await session.data(for: request)
        guard let status = (response as? HTTPURLResponse)?.statusCode else { throw APIError.badResponse }
        switch status {
        case 200..<300: return data
        case 401: throw APIError.wrongPIN
        default:
            throw APIError.server(status, Self.failureMessage(in: data))
        }
    }

    /// VoiceStudio sends `detail` as text, or as an object with a `message`.
    private static func failureMessage(in data: Data) -> String? {
        let body = (try? JSONSerialization.jsonObject(with: data)) as? [String: Any]
        let detail = body?["detail"]
        return detail as? String ?? (detail as? [String: Any])?["message"] as? String
    }

    private func decode<T: Decodable>(_ type: T.Type, from data: Data) throws -> T {
        do { return try JSONDecoder().decode(type, from: data) } catch { throw APIError.badResponse }
    }
}

extension String {
    /// Arabic keyboards type ١٢٣, which a server can't match against 123.
    var asciiDigits: String {
        String(map { character in
            guard character.unicodeScalars.first?.properties.generalCategory == .decimalNumber,
                  let value = character.wholeNumberValue else { return character }
            return Character(String(value))
        })
    }
}

struct MultipartForm: Sendable {
    private let boundary = "VoiceStudio-\(UUID().uuidString)"
    private var parts = Data()

    var contentType: String { "multipart/form-data; boundary=\(boundary)" }
    var body: Data { parts + Data("--\(boundary)--\r\n".utf8) }

    mutating func field(_ name: String, _ value: String) {
        parts += Data("--\(boundary)\r\nContent-Disposition: form-data; name=\"\(name)\"\r\n\r\n\(value)\r\n".utf8)
    }

    mutating func file(_ name: String, filename: String, data: Data) {
        let mime = Self.mimeType(for: filename)
        parts += Data("--\(boundary)\r\nContent-Disposition: form-data; name=\"\(name)\"; filename=\"\(filename)\"\r\nContent-Type: \(mime)\r\n\r\n".utf8)
        parts += data
        parts += Data("\r\n".utf8)
    }

    private static func mimeType(for filename: String) -> String {
        switch URL(fileURLWithPath: filename).pathExtension.lowercased() {
        case "mp3": "audio/mpeg"
        case "m4a", "mp4": "audio/mp4"
        case "ogg": "audio/ogg"
        case "flac": "audio/flac"
        case "aac": "audio/aac"
        case "caf": "audio/x-caf"
        default: "audio/wav"
        }
    }
}
