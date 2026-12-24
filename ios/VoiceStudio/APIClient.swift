import Foundation

enum APIError: LocalizedError, Equatable {
    case badAddress
    case wrongPIN
    case server(Int, String?)
    case badResponse
    case unsupportedOnBackend(String)

    var errorDescription: String? {
        switch self {
        case .badAddress: String(localized: "That server address isn't valid.")
        case .wrongPIN: String(localized: "Wrong PIN. Check the PIN shown on your computer.")
        case .server(let status, let detail):
            detail ?? String(localized: "The server returned error \(status).")
        case .badResponse: String(localized: "That address didn't answer like an AyyGit server.")
        case .unsupportedOnBackend(let feature):
            String(localized: "\(feature) is not supported by this server.")
        }
    }
}

/// Talks to either a VoiceStudio server (:3901) or a VoiceStudio-Integrated server (:8000).
struct APIClient: Sendable {
    /// Parsed components of a pasted share link or server address.
    struct ShareLink: Equatable, Sendable {
        let address: String
        let pin: String?
    }

    /// VoiceStudio's "Share on your network" listens here unless configured otherwise.
    static let sharePort = 3901

    let baseURL: URL
    let backend: ServerBackend
    private let pin: String
    private let session: URLSession

    init(
        address: String,
        pin: String,
        backend: ServerBackend = .voiceStudio,
        session: URLSession = .shared
    ) throws {
        guard let url = Self.baseURL(from: address, defaultPort: backend.defaultPort) else {
            throw APIError.badAddress
        }
        self.baseURL = url
        self.backend = backend
        self.pin = pin.asciiDigits.trimmingCharacters(in: .whitespacesAndNewlines)
        self.session = session
    }

    /// Accepts what people actually type: a bare IP, a host and port, or a pasted share link.
    static func baseURL(from address: String, defaultPort: Int = sharePort) -> URL? {
        var text = address.asciiDigits.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !text.isEmpty, !text.contains(where: \.isWhitespace) else { return nil }
        if !text.contains("://") { text = "http://" + text }
        guard var parts = URLComponents(string: text),
              let scheme = parts.scheme?.lowercased(), ["http", "https"].contains(scheme),
              let host = parts.host, !host.isEmpty
        else { return nil }
        if scheme == "http", parts.port == nil { parts.port = defaultPort }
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

    /// VoiceStudio refuses renaming, deleting and its admin tools over the network, even with
    /// the right PIN. Those are only offered when the app runs on the server's own computer.
    var canManage: Bool {
        guard backend == .voiceStudio else { return true }
        let host = baseURL.host() ?? ""
        return ["localhost", "::1", "[::1]"].contains(host) || host.hasPrefix("127.")
    }

    // MARK: - Voices

    func voices() async throws -> [Voice] {
        switch backend {
        case .voiceStudio:
            return try decode([Voice].self, from: await send(request("profiles")))
        case .integrated:
            struct Response: Decodable { let voices: [Voice] }
            let req = request("voices", queryItems: [URLQueryItem(name: "limit", value: "100")])
            return try decode(Response.self, from: await send(req)).voices
        }
    }

    func voiceAudio(id: String) async throws -> Data {
        switch backend {
        case .voiceStudio:
            return try await send(request("profiles/\(id)/audio"))
        case .integrated:
            return try await send(request("voices/\(id)/audio"))
        }
    }

    func createVoice(
        name: String,
        language: String,
        audio: Data,
        fileExtension: String = "wav",
        description: String = ""
    ) async throws {
        switch backend {
        case .voiceStudio:
            var form = MultipartForm()
            form.field("name", name)
            form.field("kind", "clone")
            form.field("language", language)
            form.file("ref_audio", filename: "voice.\(fileExtension.lowercased())", data: audio)
            _ = try await send(request("profiles", form: form))
        case .integrated:
            var form = MultipartForm()
            let ext = fileExtension.isEmpty ? "wav" : fileExtension.lowercased()
            form.file("file", filename: "voice.\(ext)", data: audio)
            let code = SpeechLanguage.fromServerCode(language)?.isoCode ?? "ar"
            let req = request(
                "voices/create",
                queryItems: [
                    URLQueryItem(name: "name", value: name),
                    URLQueryItem(name: "description", value: description),
                    URLQueryItem(name: "language", value: code),
                ],
                form: form
            )
            _ = try await send(req)
        }
    }

    func designVoice(name: String, language: String, design: VoiceDesign) async throws {
        guard backend == .voiceStudio else {
            throw APIError.unsupportedOnBackend(String(localized: "Voice design"))
        }
        var form = MultipartForm()
        form.field("name", name)
        form.field("kind", "design")
        form.field("language", language)
        form.field("instruct", design.instruct)
        form.field("vd_states", String(decoding: try JSONEncoder().encode(design.states), as: UTF8.self))
        _ = try await send(request("profiles", form: form))
    }

    func describeVoice(description: String) async throws -> DescribedVoice {
        guard backend == .voiceStudio else {
            throw APIError.unsupportedOnBackend(String(localized: "AI voice description"))
        }
        let req = try request("design/describe", method: "POST", json: ["description": description])
        return try decode(DescribedVoice.self, from: await send(req))
    }

    func mergeVoices(
        voiceIDs: [String],
        weights: [Double],
        name: String,
        language: String,
        description: String = ""
    ) async throws {
        switch backend {
        case .integrated:
            var items = voiceIDs.map { URLQueryItem(name: "voice_ids", value: $0) }
            items += weights.map { URLQueryItem(name: "weights", value: String(format: "%.3f", $0)) }
            let code = SpeechLanguage.fromServerCode(language)?.isoCode ?? "ar"
            items.append(URLQueryItem(name: "name", value: name))
            items.append(URLQueryItem(name: "description", value: description))
            items.append(URLQueryItem(name: "language", value: code))
            var req = request("voices/merge", queryItems: items)
            req.httpMethod = "POST"
            req.timeoutInterval = 300
            _ = try await send(req)
        case .voiceStudio:
            // Download each selected voice's reference audio, blend PCM locally, and save as a new voice.
            var clips: [(Data, Double)] = []
            for (index, id) in voiceIDs.enumerated() {
                let data = try await voiceAudio(id: id)
                let weight = index < weights.count ? weights[index] : 1.0
                clips.append((data, weight))
            }
            let blended = try AudioBlender.blendWAV(clips: clips)
            try await createVoice(name: name, language: language, audio: blended, fileExtension: "wav")
        }
    }

    func renameVoice(id: String, to name: String) async throws {
        guard backend == .voiceStudio else {
            throw APIError.unsupportedOnBackend(String(localized: "Renaming voices"))
        }
        _ = try await send(request("profiles/\(id)", method: "PUT", json: ["name": name]))
    }

    func deleteVoice(id: String) async throws {
        switch backend {
        case .voiceStudio:
            _ = try await send(request("profiles/\(id)", method: "DELETE"))
        case .integrated:
            _ = try await send(request("voices/\(id)", method: "DELETE"))
        }
    }

    // MARK: - Voice Gallery (Archetypes)

    func archetypes(query: String? = nil, featuredOnly: Bool = false, limit: Int = 80) async throws -> [Archetype] {
        guard backend == .voiceStudio else {
            throw APIError.unsupportedOnBackend(String(localized: "Voice gallery"))
        }
        var items: [URLQueryItem] = [URLQueryItem(name: "limit", value: String(limit))]
        if let query, !query.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty {
            items.append(URLQueryItem(name: "q", value: query))
        }
        if featuredOnly {
            items.append(URLQueryItem(name: "featured", value: "true"))
        }
        struct Response: Decodable { let items: [Archetype] }
        return try decode(Response.self, from: await send(request("archetypes", queryItems: items))).items
    }

    func archetypePreview(id: String) async throws -> Data {
        guard backend == .voiceStudio else {
            throw APIError.unsupportedOnBackend(String(localized: "Voice gallery"))
        }
        var req = request("archetypes/\(id)/preview")
        req.timeoutInterval = 180
        return try await send(req)
    }

    func useArchetype(id: String, customName: String? = nil) async throws {
        guard backend == .voiceStudio else {
            throw APIError.unsupportedOnBackend(String(localized: "Voice gallery"))
        }
        var items: [URLQueryItem] = []
        if let customName, !customName.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty {
            items.append(URLQueryItem(name: "name", value: customName))
        }
        var req = request("archetypes/\(id)/use", queryItems: items)
        req.httpMethod = "POST"
        req.timeoutInterval = 300
        _ = try await send(req)
    }

    // MARK: - Speech Generation & Effects

    func effectPresets() async throws -> [EffectPreset] {
        guard backend == .voiceStudio else { return [] }
        struct Response: Decodable { let presets: [EffectPreset] }
        return try decode(Response.self, from: await send(request("engines/effects/presets"))).presets
    }

    func generate(
        text: String,
        voiceID: String,
        language: String,
        speed: Double = 1,
        options: GenerationOptions? = nil
    ) async throws -> Data {
        switch backend {
        case .voiceStudio:
            let opts = options ?? GenerationOptions(speed: speed)
            var form = MultipartForm()
            form.field("text", text)
            form.field("profile_id", voiceID)
            form.field("language", language)
            form.field("speed", String(format: "%.2f", opts.speed))
            if options != nil {
                form.field("effect_preset", opts.effectPreset)
                form.field("denoise", opts.denoise ? "true" : "false")
                form.field("postprocess_output", opts.postprocess ? "true" : "false")
                form.field("pronounce", opts.pronounce ? "true" : "false")
                form.field("num_step", String(opts.numSteps))
                let trimmedInstruct = opts.instruct.trimmingCharacters(in: .whitespacesAndNewlines)
                if !trimmedInstruct.isEmpty {
                    form.field("instruct", trimmedInstruct)
                }
                if let seed = opts.seed {
                    form.field("seed", String(seed))
                }
            }
            return try await send(request("generate", form: form))
        case .integrated:
            let code = SpeechLanguage.fromServerCode(language)?.isoCode ?? "ar"
            var req = request(
                "synthesis/voice",
                queryItems: [
                    URLQueryItem(name: "text", value: text),
                    URLQueryItem(name: "voice_id", value: voiceID),
                    URLQueryItem(name: "language", value: code),
                ]
            )
            req.httpMethod = "POST"
            req.timeoutInterval = 300
            return try await send(req)
        }
    }

    func synthesizeDefault(text: String, language: SpeechLanguage) async throws -> Data {
        guard backend == .integrated else {
            throw APIError.unsupportedOnBackend(String(localized: "Default voice synthesis"))
        }
        var req = request(
            "synthesize",
            queryItems: [
                URLQueryItem(name: "text", value: text),
                URLQueryItem(name: "language", value: language.isoCode),
            ]
        )
        req.httpMethod = "POST"
        req.timeoutInterval = 300
        return try await send(req)
    }

    // MARK: - History

    func history() async throws -> [Take] {
        guard backend == .voiceStudio else { return [] }
        return try decode([Take].self, from: await send(request("history")))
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

    func clearHistory() async throws {
        guard backend == .voiceStudio else { return }
        _ = try await send(request("history", method: "DELETE"))
    }

    // MARK: - Transcription & AI Conversation

    func transcribe(audio: Data, fileExtension: String = "wav", language: SpeechLanguage = .auto) async throws -> String {
        var form = MultipartForm()
        let ext = fileExtension.isEmpty ? "wav" : fileExtension.lowercased()
        struct Transcript: Decodable { let text: String }
        switch backend {
        case .voiceStudio:
            form.file("audio", filename: "audio.\(ext)", data: audio)
            return try decode(Transcript.self, from: await send(request("transcribe", form: form))).text
        case .integrated:
            form.file("file", filename: "audio.\(ext)", data: audio)
            let req = request(
                "transcribe",
                queryItems: [URLQueryItem(name: "language", value: language.isoCode)],
                form: form
            )
            return try decode(Transcript.self, from: await send(req)).text
        }
    }

    func conversation(audio: Data, fileExtension: String = "wav", language: SpeechLanguage = .arabic) async throws -> ConversationReply {
        guard backend == .integrated else {
            throw APIError.unsupportedOnBackend(String(localized: "AI Conversation"))
        }
        var form = MultipartForm()
        let ext = fileExtension.isEmpty ? "wav" : fileExtension.lowercased()
        form.file("file", filename: "audio.\(ext)", data: audio)
        let req = request(
            "conversation",
            queryItems: [URLQueryItem(name: "language", value: language.isoCode)],
            form: form
        )
        return try decode(ConversationReply.self, from: await send(req))
    }

    // MARK: - Studio Tools (Audio Cleaner, Pronunciation, Watermark, Server Monitor)

    func cleanAudio(audio: Data, fileExtension: String = "wav") async throws -> Data {
        guard backend == .voiceStudio else {
            throw APIError.unsupportedOnBackend(String(localized: "Vocal cleaner"))
        }
        var form = MultipartForm()
        let ext = fileExtension.isEmpty ? "wav" : fileExtension.lowercased()
        form.file("audio", filename: "audio.\(ext)", data: audio)
        return try await send(request("clean-audio", form: form))
    }

    func pronunciationEntries() async throws -> [PronunciationEntry] {
        guard backend == .voiceStudio else {
            throw APIError.unsupportedOnBackend(String(localized: "Pronunciation dictionary"))
        }
        return try decode([PronunciationEntry].self, from: await send(request("pronunciation")))
    }

    func createPronunciation(_ entry: PronunciationEntry) async throws -> PronunciationEntry {
        guard backend == .voiceStudio else {
            throw APIError.unsupportedOnBackend(String(localized: "Pronunciation dictionary"))
        }
        struct Payload: Encodable {
            let term: String
            let replacement: String
            let type: String
            let language: String
            let enabled: Bool
        }
        let body = Payload(
            term: entry.term,
            replacement: entry.replacement,
            type: entry.type,
            language: entry.language,
            enabled: entry.enabled
        )
        let req = try request("pronunciation", method: "POST", json: body)
        return try decode(PronunciationEntry.self, from: await send(req))
    }

    func updatePronunciation(id: String, enabled: Bool) async throws {
        guard backend == .voiceStudio else { return }
        struct Payload: Encodable { let enabled: Bool }
        _ = try await send(request("pronunciation/\(id)", method: "PUT", json: Payload(enabled: enabled)))
    }

    func deletePronunciation(id: String) async throws {
        guard backend == .voiceStudio else { return }
        _ = try await send(request("pronunciation/\(id)", method: "DELETE"))
    }

    func detectWatermark(audio: Data, fileExtension: String = "wav") async throws -> WatermarkResult {
        guard backend == .voiceStudio else {
            throw APIError.unsupportedOnBackend(String(localized: "Watermark detection"))
        }
        var form = MultipartForm()
        let ext = fileExtension.isEmpty ? "wav" : fileExtension.lowercased()
        form.file("file", filename: "audio.\(ext)", data: audio)
        return try decode(WatermarkResult.self, from: await send(request("watermark/detect", form: form)))
    }

    func sysInfo() async throws -> ServerSysInfo {
        guard backend == .voiceStudio else {
            throw APIError.unsupportedOnBackend(String(localized: "System monitor"))
        }
        return try decode(ServerSysInfo.self, from: await send(request("sysinfo")))
    }

    func integratedStats() async throws -> IntegratedStats {
        guard backend == .integrated else {
            throw APIError.unsupportedOnBackend(String(localized: "Integrated stats"))
        }
        return try decode(IntegratedStats.self, from: await send(request("stats")))
    }

    func flushMemory(unloadModel: Bool = false) async throws {
        guard backend == .voiceStudio else { return }
        var req = request(
            "system/flush-memory",
            queryItems: [URLQueryItem(name: "unload_model", value: unloadModel ? "true" : "false")]
        )
        req.httpMethod = "POST"
        _ = try await send(req)
    }

    // MARK: - Networking

    private func request(_ path: String, queryItems: [URLQueryItem] = [], form: MultipartForm? = nil) -> URLRequest {
        var url = baseURL.appending(path: path)
        if !queryItems.isEmpty, var components = URLComponents(url: url, resolvingAgainstBaseURL: false) {
            components.queryItems = queryItems
            if let composed = components.url { url = composed }
        }
        var request = URLRequest(url: url)
        if !pin.isEmpty { request.setValue(pin, forHTTPHeaderField: "x-omnivoice-pin") }
        // A share PIN is all digits; anything else is a server access key.
        if !pin.isEmpty, !pin.allSatisfy(\.isNumber) {
            request.setValue("Bearer \(pin)", forHTTPHeaderField: "Authorization")
        }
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
    private let boundary = "AyyGit-\(UUID().uuidString)"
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
