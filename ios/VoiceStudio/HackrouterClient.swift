import Foundation

/// Errors returned by the hackrouter.ai LLM API.
enum HackrouterError: LocalizedError, Equatable, Sendable {
    case missingAPIKey
    case invalidAPIKey
    case insufficientBalance(String?)
    case rateLimited(retryAfter: Int?)
    case apiError(status: Int, code: String?, message: String?)
    case badResponse
    case emptyReply

    var errorDescription: String? {
        switch self {
        case .missingAPIKey:
            String(localized: "Add your hackrouter.ai API key in Hackrouter settings first.")
        case .invalidAPIKey:
            String(localized: "Invalid hackrouter.ai API key. Check your key or create a new one.")
        case .insufficientBalance(let message):
            message ?? String(localized: "Your hackrouter.ai balance or key limit has been reached.")
        case .rateLimited(let retryAfter):
            if let retryAfter {
                String(localized: "Rate limited by hackrouter.ai. Try again in \(retryAfter) seconds.")
            } else {
                String(localized: "Rate limited by hackrouter.ai. Please wait a moment and try again.")
            }
        case .apiError(let status, _, let message):
            message ?? String(localized: "hackrouter.ai returned error \(status).")
        case .badResponse:
            String(localized: "Unexpected response from hackrouter.ai.")
        case .emptyReply:
            String(localized: "The model returned an empty reply.")
        }
    }
}

/// A model entry returned by `GET https://api.hackrouter.ai/v1/models`.
struct HackrouterModel: Codable, Identifiable, Equatable, Hashable, Sendable {
    struct Prices: Codable, Equatable, Hashable, Sendable {
        let inputTokens: String?
        let outputTokens: String?
        let cacheReadTokens: String?

        private enum CodingKeys: String, CodingKey {
            case inputTokens = "input_tokens"
            case outputTokens = "output_tokens"
            case cacheReadTokens = "cache_read_tokens"
        }
    }

    let id: String
    let contextLength: Int?
    let maxOutputTokens: Int?
    let endpoints: [String]
    let prices: Prices?

    init(
        id: String,
        contextLength: Int? = nil,
        maxOutputTokens: Int? = nil,
        endpoints: [String] = ["openai_chat"],
        prices: Prices? = nil
    ) {
        self.id = id
        self.contextLength = contextLength
        self.maxOutputTokens = maxOutputTokens
        self.endpoints = endpoints
        self.prices = prices
    }

    private enum CodingKeys: String, CodingKey {
        case id, endpoints, prices
        case contextLength = "context_length"
        case maxOutputTokens = "max_output_tokens"
    }

    init(from decoder: Decoder) throws {
        let values = try decoder.container(keyedBy: CodingKeys.self)
        id = try values.decode(String.self, forKey: .id)
        contextLength = try values.decodeIfPresent(Int.self, forKey: .contextLength)
        maxOutputTokens = try values.decodeIfPresent(Int.self, forKey: .maxOutputTokens)
        endpoints = try values.decodeIfPresent([String].self, forKey: .endpoints) ?? []
        prices = try values.decodeIfPresent(Prices.self, forKey: .prices)
    }

    var supportsChat: Bool {
        endpoints.isEmpty || endpoints.contains("openai_chat")
    }

    var formattedContextLength: String? {
        guard let contextLength, contextLength > 0 else { return nil }
        if contextLength >= 1_000_000 {
            let millions = Double(contextLength) / 1_000_000.0
            return millions >= 1.0 && abs(millions.rounded() - millions) < 0.06
                ? "\(Int(millions.rounded()))M"
                : String(format: "%.1fM", millions)
        }
        return "\(contextLength / 1000)K"
    }

    var priceSummary: String? {
        guard let input = prices?.inputTokens, let output = prices?.outputTokens else { return nil }
        return "$\(input) / $\(output) per 1M"
    }

    /// Built-in catalog used before live `/v1/models` data is fetched.
    static let fallbackModels: [HackrouterModel] = [
        HackrouterModel(
            id: "deepseek-v4.1-flash",
            contextLength: 1_048_576,
            maxOutputTokens: 65_536,
            endpoints: ["openai_chat", "openai_responses", "anthropic_messages"],
            prices: Prices(inputTokens: "0.24", outputTokens: "1.05", cacheReadTokens: "0.03")
        ),
        HackrouterModel(
            id: "deepseek-v4.1-flash-uncensored",
            contextLength: 1_048_576,
            maxOutputTokens: 65_536,
            endpoints: ["openai_chat", "openai_responses", "anthropic_messages"],
            prices: Prices(inputTokens: "0.24", outputTokens: "1.05", cacheReadTokens: "0.03")
        ),
        HackrouterModel(
            id: "glm-5.3-flash",
            contextLength: 200_000,
            maxOutputTokens: 65_536,
            endpoints: ["openai_chat", "openai_responses", "anthropic_messages"],
            prices: Prices(inputTokens: "0.24", outputTokens: "1.26", cacheReadTokens: "0.09")
        ),
        HackrouterModel(
            id: "glm-5.3-uncensored",
            contextLength: 1_000_000,
            maxOutputTokens: 128_000,
            endpoints: ["openai_chat", "openai_responses", "anthropic_messages"],
            prices: Prices(inputTokens: "2.70", outputTokens: "5.40", cacheReadTokens: "2.70")
        ),
        HackrouterModel(
            id: "qwen4-35b-uncensored",
            contextLength: 1_000_000,
            maxOutputTokens: 128_000,
            endpoints: ["openai_chat", "openai_responses", "anthropic_messages"],
            prices: Prices(inputTokens: "0.135", outputTokens: "0.45", cacheReadTokens: "0.135")
        ),
        HackrouterModel(
            id: "kimi-k3.1-pro",
            contextLength: 1_048_576,
            maxOutputTokens: 65_536,
            endpoints: ["openai_chat", "openai_responses", "anthropic_messages"],
            prices: Prices(inputTokens: "5.40", outputTokens: "12.00", cacheReadTokens: "0.60")
        ),
        HackrouterModel(
            id: "kimi-k3.1-pro-uncensored",
            contextLength: 1_000_000,
            maxOutputTokens: 128_000,
            endpoints: ["openai_chat", "openai_responses", "anthropic_messages"],
            prices: Prices(inputTokens: "3.50", outputTokens: "7.00", cacheReadTokens: "3.50")
        ),
    ]
}

/// Account balance and API key quota returned by `GET https://api.hackrouter.ai/v1/account`.
struct HackrouterAccount: Decodable, Equatable, Sendable {
    struct APIKeyInfo: Decodable, Equatable, Sendable {
        let id: String
        let monthlyLimit: String?

        private enum CodingKeys: String, CodingKey {
            case id
            case monthlyLimit = "monthly_limit"
        }
    }

    let id: String
    let balance: String
    let apiKey: APIKeyInfo?

    private enum CodingKeys: String, CodingKey {
        case id, balance
        case apiKey = "api_key"
    }
}

/// A single OpenAI-format chat message sent to `POST /v1/chat/completions`.
struct HackrouterMessage: Codable, Equatable, Sendable {
    enum Role: String, Codable, Sendable {
        case system
        case user
        case assistant
    }

    let role: Role
    let content: String
}

/// Assistant reply returned by `POST /v1/chat/completions`.
struct HackrouterChatReply: Equatable, Sendable {
    let text: String
    let model: String
    let requestID: String?
    let promptTokens: Int?
    let completionTokens: Int?
}

/// Client for the hackrouter.ai OpenAI-compatible LLM API (`https://api.hackrouter.ai/v1`).
struct HackrouterClient: Sendable {
    static let defaultBaseURL = URL(string: "https://api.hackrouter.ai/v1")!
    static let defaultModelID = "deepseek-v4.1-flash"
    static let defaultSystemPrompt =
        "You are a helpful voice assistant. Keep replies natural, clear, and concise so they sound great when spoken aloud."

    let baseURL: URL
    private let apiKey: String
    private let session: URLSession

    init(
        apiKey: String,
        baseURL: URL = HackrouterClient.defaultBaseURL,
        session: URLSession = .shared
    ) {
        self.apiKey = apiKey.trimmingCharacters(in: .whitespacesAndNewlines)
        self.baseURL = baseURL
        self.session = session
    }

    var hasAPIKey: Bool {
        !apiKey.isEmpty
    }

    /// Lists models available on hackrouter.ai. Does not require an API key.
    func models() async throws -> [HackrouterModel] {
        struct ModelsResponse: Decodable {
            let data: [HackrouterModel]
        }
        let req = makeRequest(path: "models", method: "GET", requiresAuth: false)
        let (data, _) = try await send(req)
        let decoded = try decode(ModelsResponse.self, from: data)
        return decoded.data.filter(\.supportsChat)
    }

    /// Fetches account balance and verifies that the configured API key is valid.
    func account() async throws -> HackrouterAccount {
        guard hasAPIKey else { throw HackrouterError.missingAPIKey }
        let req = makeRequest(path: "account", method: "GET", requiresAuth: true)
        let (data, _) = try await send(req)
        return try decode(HackrouterAccount.self, from: data)
    }

    /// Sends a chat completion request and returns the assistant's reply text.
    func chat(
        model: String,
        messages: [HackrouterMessage],
        systemPrompt: String? = nil,
        maxTokens: Int? = 1024,
        temperature: Double? = nil
    ) async throws -> HackrouterChatReply {
        guard hasAPIKey else { throw HackrouterError.missingAPIKey }

        var payloadMessages: [HackrouterMessage] = []
        if let systemPrompt {
            let trimmed = systemPrompt.trimmingCharacters(in: .whitespacesAndNewlines)
            if !trimmed.isEmpty {
                payloadMessages.append(HackrouterMessage(role: .system, content: trimmed))
            }
        }
        payloadMessages.append(contentsOf: messages)

        struct RequestBody: Encodable {
            let model: String
            let messages: [HackrouterMessage]
            let maxTokens: Int?
            let temperature: Double?

            private enum CodingKeys: String, CodingKey {
                case model, messages, temperature
                case maxTokens = "max_tokens"
            }
        }

        struct ResponseBody: Decodable {
            struct Choice: Decodable {
                struct Message: Decodable {
                    let content: String?
                }
                let message: Message
            }
            struct Usage: Decodable {
                let promptTokens: Int?
                let completionTokens: Int?

                private enum CodingKeys: String, CodingKey {
                    case promptTokens = "prompt_tokens"
                    case completionTokens = "completion_tokens"
                }
            }
            let model: String?
            let choices: [Choice]
            let usage: Usage?
        }

        let body = RequestBody(
            model: model,
            messages: payloadMessages,
            maxTokens: maxTokens,
            temperature: temperature
        )
        var req = makeRequest(path: "chat/completions", method: "POST", requiresAuth: true)
        req.setValue("application/json", forHTTPHeaderField: "Content-Type")
        req.httpBody = try JSONEncoder().encode(body)
        req.timeoutInterval = 120

        let (data, httpResponse) = try await send(req)
        let decoded = try decode(ResponseBody.self, from: data)
        guard let rawContent = decoded.choices.first?.message.content else {
            throw HackrouterError.emptyReply
        }
        let text = rawContent.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !text.isEmpty else {
            throw HackrouterError.emptyReply
        }

        return HackrouterChatReply(
            text: text,
            model: decoded.model ?? model,
            requestID: httpResponse.value(forHTTPHeaderField: "x-request-id"),
            promptTokens: decoded.usage?.promptTokens,
            completionTokens: decoded.usage?.completionTokens
        )
    }

    /// Builds a chronological message array from newest-first `ConversationTurn` items plus a new prompt.
    static func conversationMessages(
        history newestFirst: [ConversationTurn],
        newUserText: String,
        maxTurns: Int = 10
    ) -> [HackrouterMessage] {
        let recentChronological = newestFirst.prefix(maxTurns).reversed()
        var messages: [HackrouterMessage] = []
        for turn in recentChronological {
            let user = turn.userText.trimmingCharacters(in: .whitespacesAndNewlines)
            let bot = turn.botText.trimmingCharacters(in: .whitespacesAndNewlines)
            if !user.isEmpty {
                messages.append(HackrouterMessage(role: .user, content: user))
            }
            if !bot.isEmpty {
                messages.append(HackrouterMessage(role: .assistant, content: bot))
            }
        }
        messages.append(HackrouterMessage(role: .user, content: newUserText))
        return messages
    }

    /// Combines the user's base system prompt with an optional language direction for spoken replies.
    static func systemPrompt(base: String, language: SpeechLanguage) -> String {
        let trimmedBase = base.trimmingCharacters(in: .whitespacesAndNewlines)
        let effectiveBase = trimmedBase.isEmpty ? defaultSystemPrompt : trimmedBase
        guard language != .auto else { return effectiveBase }
        return "\(effectiveBase) Respond in \(language.rawValue) using plain spoken prose without markdown symbols."
    }

    // MARK: - Networking

    private func makeRequest(path: String, method: String, requiresAuth: Bool) -> URLRequest {
        let url = baseURL.appending(path: path)
        var request = URLRequest(url: url)
        request.httpMethod = method
        request.timeoutInterval = 30
        if requiresAuth, hasAPIKey {
            request.setValue("Bearer \(apiKey)", forHTTPHeaderField: "Authorization")
        }
        return request
    }

    private func send(_ request: URLRequest) async throws -> (Data, HTTPURLResponse) {
        let (data, response) = try await session.data(for: request)
        guard let http = response as? HTTPURLResponse else {
            throw HackrouterError.badResponse
        }
        if (200..<300).contains(http.statusCode) {
            return (data, http)
        }
        throw parseError(status: http.statusCode, headers: http, data: data)
    }

    private func parseError(status: Int, headers: HTTPURLResponse, data: Data) -> HackrouterError {
        struct ErrorEnvelope: Decodable {
            struct Detail: Decodable {
                let type: String?
                let code: String?
                let message: String?
            }
            let error: Detail?
        }

        let detail = try? JSONDecoder().decode(ErrorEnvelope.self, from: data).error
        let code = detail?.code
        let message = detail?.message

        if status == 401 || code == "invalid_api_key" {
            return .invalidAPIKey
        }
        if status == 402 || code == "insufficient_balance" || code == "key_limit_reached" {
            return .insufficientBalance(message)
        }
        if status == 429 || code == "rate_limited" {
            let retryAfter = headers.value(forHTTPHeaderField: "retry-after").flatMap(Int.init)
            return .rateLimited(retryAfter: retryAfter)
        }
        return .apiError(status: status, code: code, message: message)
    }

    private func decode<T: Decodable>(_ type: T.Type, from data: Data) throws -> T {
        do {
            return try JSONDecoder().decode(type, from: data)
        } catch {
            throw HackrouterError.badResponse
        }
    }
}
