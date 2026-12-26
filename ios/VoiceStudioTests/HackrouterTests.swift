import Foundation
import Testing
@testable import VoiceStudio

/// URLProtocol stub supporting custom status codes, response headers, and request inspection.
final class HackrouterStubProtocol: URLProtocol, @unchecked Sendable {
    nonisolated(unsafe) static var handler: (URLRequest) -> (Int, [String: String], Data) = { _ in (200, [:], Data()) }
    nonisolated(unsafe) static var lastRequest: URLRequest?
    nonisolated(unsafe) static var lastBody = ""

    override class func canInit(with request: URLRequest) -> Bool { true }
    override class func canonicalRequest(for request: URLRequest) -> URLRequest { request }
    override func stopLoading() {}

    override func startLoading() {
        Self.lastRequest = request
        var data = request.httpBody ?? Data()
        if let stream = request.httpBodyStream {
            stream.open()
            var buffer = [UInt8](repeating: 0, count: 4096)
            while stream.hasBytesAvailable {
                let count = stream.read(&buffer, maxLength: buffer.count)
                if count <= 0 { break }
                data.append(buffer, count: count)
            }
            stream.close()
        }
        Self.lastBody = String(decoding: data, as: UTF8.self)

        let (status, headers, body) = Self.handler(request)
        let response = HTTPURLResponse(
            url: request.url!,
            statusCode: status,
            httpVersion: nil,
            headerFields: headers
        )!
        client?.urlProtocol(self, didReceive: response, cacheStoragePolicy: .notAllowed)
        client?.urlProtocol(self, didLoad: body)
        client?.urlProtocolDidFinishLoading(self)
    }
}

@Suite(.serialized)
struct HackrouterTests {
    private func makeClient(
        apiKey: String = "hr-test-key",
        status: Int = 200,
        headers: [String: String] = [:],
        json: String = "{}"
    ) -> HackrouterClient {
        HackrouterStubProtocol.handler = { _ in (status, headers, Data(json.utf8)) }
        let configuration = URLSessionConfiguration.ephemeral
        configuration.protocolClasses = [HackrouterStubProtocol.self]
        return HackrouterClient(apiKey: apiKey, session: URLSession(configuration: configuration))
    }

    @Test func listsChatCompatibleModelsWithoutAuthHeader() async throws {
        let json = #"""
        {
          "object": "list",
          "data": [
            {
              "id": "deepseek-v4.1-flash",
              "context_length": 1048576,
              "max_output_tokens": 65536,
              "endpoints": ["openai_chat", "anthropic_messages"],
              "prices": {"input_tokens": "0.24", "output_tokens": "1.05", "cache_read_tokens": "0.03"}
            },
            {
              "id": "responses-only-model",
              "context_length": 128000,
              "endpoints": ["openai_responses"]
            }
          ]
        }
        """#
        let client = makeClient(apiKey: "", json: json)
        let models = try await client.models()

        #expect(models.count == 1)
        #expect(models.first?.id == "deepseek-v4.1-flash")
        #expect(models.first?.formattedContextLength == "1M")
        #expect(models.first?.priceSummary == "$0.24 / $1.05 per 1M")
        #expect(HackrouterStubProtocol.lastRequest?.url?.absoluteString == "https://api.hackrouter.ai/v1/models")
        #expect(HackrouterStubProtocol.lastRequest?.value(forHTTPHeaderField: "Authorization") == nil)
    }

    @Test func fetchesAccountBalanceWithBearerToken() async throws {
        let json = #"""
        {
          "object": "account",
          "id": "acct_123",
          "balance": "12.48",
          "api_key": { "id": "key_456", "monthly_limit": "50.00" }
        }
        """#
        let account = try await makeClient(apiKey: "  hr-secret  ", json: json).account()

        #expect(account.id == "acct_123")
        #expect(account.balance == "12.48")
        #expect(account.apiKey?.monthlyLimit == "50.00")
        #expect(HackrouterStubProtocol.lastRequest?.url?.absoluteString == "https://api.hackrouter.ai/v1/account")
        #expect(HackrouterStubProtocol.lastRequest?.value(forHTTPHeaderField: "Authorization") == "Bearer hr-secret")
    }

    @Test func accountAndChatRequireAPIKey() async {
        let client = makeClient(apiKey: "   ")
        await #expect(throws: HackrouterError.missingAPIKey) {
            try await client.account()
        }
        await #expect(throws: HackrouterError.missingAPIKey) {
            try await client.chat(
                model: HackrouterClient.defaultModelID,
                messages: [HackrouterMessage(role: .user, content: "Hi")]
            )
        }
    }

    @Test func chatSendsOpenAICompatibleRequestAndParsesReply() async throws {
        let json = #"""
        {
          "id": "chatcmpl_1",
          "model": "deepseek-v4.1-flash",
          "choices": [
            { "index": 0, "message": { "role": "assistant", "content": "  Hello from Hackrouter!  " } }
          ],
          "usage": { "prompt_tokens": 42, "completion_tokens": 9 }
        }
        """#
        let client = makeClient(
            apiKey: "hr-live-123",
            headers: ["x-request-id": "req_0193"],
            json: json
        )
        let reply = try await client.chat(
            model: "deepseek-v4.1-flash",
            messages: [HackrouterMessage(role: .user, content: "Hello")],
            systemPrompt: "Be concise.",
            maxTokens: 256
        )

        #expect(reply.text == "Hello from Hackrouter!")
        #expect(reply.model == "deepseek-v4.1-flash")
        #expect(reply.requestID == "req_0193")
        #expect(reply.promptTokens == 42)
        #expect(reply.completionTokens == 9)
        #expect(HackrouterStubProtocol.lastRequest?.httpMethod == "POST")
        #expect(HackrouterStubProtocol.lastRequest?.url?.absoluteString == "https://api.hackrouter.ai/v1/chat/completions")
        #expect(HackrouterStubProtocol.lastRequest?.value(forHTTPHeaderField: "Authorization") == "Bearer hr-live-123")
        #expect(HackrouterStubProtocol.lastRequest?.value(forHTTPHeaderField: "Content-Type") == "application/json")

        let sent = try JSONSerialization.jsonObject(with: Data(HackrouterStubProtocol.lastBody.utf8)) as? [String: Any]
        #expect(sent?["model"] as? String == "deepseek-v4.1-flash")
        #expect(sent?["max_tokens"] as? Int == 256)
        let sentMessages = sent?["messages"] as? [[String: String]]
        #expect(sentMessages?.count == 2)
        #expect(sentMessages?[0]["role"] == "system")
        #expect(sentMessages?[0]["content"] == "Be concise.")
        #expect(sentMessages?[1]["role"] == "user")
        #expect(sentMessages?[1]["content"] == "Hello")
    }

    @Test func mapsHackrouterErrorCodes() async {
        let invalidKey = makeClient(
            status: 401,
            json: #"{"error":{"type":"auth_error","code":"invalid_api_key","message":"Bad key"}}"#
        )
        await #expect(throws: HackrouterError.invalidAPIKey) {
            try await invalidKey.account()
        }

        let noBalance = makeClient(
            status: 402,
            json: #"{"error":{"type":"billing_error","code":"insufficient_balance","message":"Top up balance"}}"#
        )
        await #expect(throws: HackrouterError.insufficientBalance("Top up balance")) {
            try await noBalance.chat(
                model: "deepseek-v4.1-flash",
                messages: [HackrouterMessage(role: .user, content: "Hi")]
            )
        }

        let rateLimited = makeClient(
            status: 429,
            headers: ["retry-after": "15"],
            json: #"{"error":{"type":"rate_limit_error","code":"rate_limited","message":"Slow down"}}"#
        )
        await #expect(throws: HackrouterError.rateLimited(retryAfter: 15)) {
            try await rateLimited.chat(
                model: "deepseek-v4.1-flash",
                messages: [HackrouterMessage(role: .user, content: "Hi")]
            )
        }

        let missingModel = makeClient(
            status: 404,
            json: #"{"error":{"type":"not_found","code":"model_not_found","message":"Unknown model"}}"#
        )
        await #expect(throws: HackrouterError.apiError(status: 404, code: "model_not_found", message: "Unknown model")) {
            try await missingModel.chat(
                model: "nope",
                messages: [HackrouterMessage(role: .user, content: "Hi")]
            )
        }
    }

    @Test func rejectsEmptyAssistantReply() async {
        let client = makeClient(json: #"{"choices":[{"message":{"content":"   \n  "}}]}"#)
        await #expect(throws: HackrouterError.emptyReply) {
            try await client.chat(
                model: "deepseek-v4.1-flash",
                messages: [HackrouterMessage(role: .user, content: "Hi")]
            )
        }
    }

    @Test func buildsChronologicalConversationHistoryWithLimit() {
        // Newest-first as stored in AppModel.conversationTurns
        let newest = ConversationTurn(userText: "Second Q", botText: "Second A")
        let older = ConversationTurn(userText: "First Q", botText: "First A")
        let oldest = ConversationTurn(userText: "Dropped Q", botText: "Dropped A")

        let messages = HackrouterClient.conversationMessages(
            history: [newest, older, oldest],
            newUserText: "Third Q",
            maxTurns: 2
        )

        #expect(messages == [
            HackrouterMessage(role: .user, content: "First Q"),
            HackrouterMessage(role: .assistant, content: "First A"),
            HackrouterMessage(role: .user, content: "Second Q"),
            HackrouterMessage(role: .assistant, content: "Second A"),
            HackrouterMessage(role: .user, content: "Third Q"),
        ])
    }

    @Test func appendsLanguageDirectionToSystemPrompt() {
        let arabic = HackrouterClient.systemPrompt(base: "Be brief.", language: .arabic)
        #expect(arabic.contains("Be brief."))
        #expect(arabic.contains("Arabic"))

        let auto = HackrouterClient.systemPrompt(base: "Be brief.", language: .auto)
        #expect(auto == "Be brief.")
    }
}
