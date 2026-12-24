import Foundation
import Testing
@testable import VoiceStudio

/// Answers every request from `handler` and remembers what was sent.
final class StubProtocol: URLProtocol, @unchecked Sendable {
    nonisolated(unsafe) static var handler: (URLRequest) -> (Int, Data) = { _ in (200, Data()) }
    nonisolated(unsafe) static var last: URLRequest?
    nonisolated(unsafe) static var lastBody = ""

    override class func canInit(with request: URLRequest) -> Bool { true }
    override class func canonicalRequest(for request: URLRequest) -> URLRequest { request }
    override func stopLoading() {}

    override func startLoading() {
        Self.last = request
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
        let (status, body) = Self.handler(request)
        let response = HTTPURLResponse(url: request.url!, statusCode: status, httpVersion: nil, headerFields: nil)!
        client?.urlProtocol(self, didReceive: response, cacheStoragePolicy: .notAllowed)
        client?.urlProtocol(self, didLoad: body)
        client?.urlProtocolDidFinishLoading(self)
    }
}

@Suite(.serialized)
struct APIClientTests {
    private func client(pin: String = "123456", status: Int = 200, json: String = "[]") throws -> APIClient {
        StubProtocol.handler = { _ in (status, Data(json.utf8)) }
        let configuration = URLSessionConfiguration.ephemeral
        configuration.protocolClasses = [StubProtocol.self]
        return try APIClient(address: "192.168.1.5", pin: pin, session: URLSession(configuration: configuration))
    }

    @Test(arguments: [
        ("192.168.1.5", "http://192.168.1.5:3901"),
        ("  192.168.1.5:4000/ ", "http://192.168.1.5:4000"),
        ("http://mac.local:3901/", "http://mac.local:3901"),
        ("https://studio.example.com", "https://studio.example.com"),
        ("http://192.168.1.5:3901/?pin=999999", "http://192.168.1.5:3901"),
    ])
    func normalisesAddress(input: String, expected: String) {
        #expect(APIClient.baseURL(from: input)?.absoluteString == expected)
    }

    @Test(arguments: ["", "   ", "http://", "two words", "ftp://host"])
    func rejectsBadAddress(input: String) {
        #expect(APIClient.baseURL(from: input) == nil)
    }

    @Test func listsVoicesAndSendsPin() async throws {
        let json = #"[{"id":"ab12","name":"Sara","language":"Arabic","kind":"clone","ref_text":null}]"#
        let voices = try await client(json: json).voices()
        #expect(voices == [Voice(id: "ab12", name: "Sara", language: "Arabic", kind: "clone")])
        #expect(StubProtocol.last?.url?.path == "/profiles")
        #expect(StubProtocol.last?.value(forHTTPHeaderField: "x-omnivoice-pin") == "123456")
    }

    @Test func omitsPinHeaderWhenEmpty() async throws {
        _ = try await client(pin: "  ").voices()
        #expect(StubProtocol.last?.value(forHTTPHeaderField: "x-omnivoice-pin") == nil)
    }

    @Test func wrongPinIsReported() async throws {
        let api = try client(status: 401, json: #"{"detail":"PIN required"}"#)
        await #expect(throws: APIError.wrongPIN) { try await api.voices() }
    }

    @Test func serverDetailReachesTheUser() async throws {
        let api = try client(status: 400, json: #"{"detail":"engine not installed"}"#)
        await #expect(throws: APIError.server(400, "engine not installed")) { try await api.voices() }
    }

    @Test func structuredServerErrorShowsItsMessage() async throws {
        let api = try client(status: 409, json: #"{"detail":{"error":"model_not_downloaded","message":"Download the model first"}}"#)
        await #expect(throws: APIError.server(409, "Download the model first")) {
            try await api.transcribe(audio: Data())
        }
    }

    @Test func arabicDigitsWorkInPinAndAddress() async throws {
        _ = try await client(pin: "١٢٣٤٥٦").voices()
        #expect(StubProtocol.last?.value(forHTTPHeaderField: "x-omnivoice-pin") == "123456")
        #expect(APIClient.baseURL(from: "١٩٢.١٦٨.١.٥")?.absoluteString == "http://192.168.1.5:3901")
    }

    @Test @MainActor func autoConnectHappensOnlyOnce() async {
        let model = AppModel()
        model.address = "not a server"
        await model.autoConnect()
        #expect(model.errorMessage != nil)
        model.disconnect()
        await model.autoConnect()
        #expect(model.errorMessage == nil)
    }

    @Test func nonJSONErrorStillReports() async throws {
        let api = try client(status: 502, json: "<html>bad gateway</html>")
        await #expect(throws: APIError.server(502, nil)) { try await api.voices() }
    }

    @Test func otherWebPageIsNotAServer() async throws {
        let api = try client(json: "<html>router login</html>")
        await #expect(throws: APIError.badResponse) { try await api.voices() }
    }

    @Test func createVoiceSendsCloneForm() async throws {
        let api = try client(json: #"{"id":"ab12","name":"Sara","kind":"clone"}"#)
        try await api.createVoice(name: "Sara", language: "Arabic", audio: Data("WAV".utf8))
        #expect(StubProtocol.last?.httpMethod == "POST")
        #expect(StubProtocol.last?.url?.path == "/profiles")
        #expect(StubProtocol.lastBody.contains("name=\"name\"\r\n\r\nSara"))
        #expect(StubProtocol.lastBody.contains("name=\"kind\"\r\n\r\nclone"))
        #expect(StubProtocol.lastBody.contains("name=\"language\"\r\n\r\nArabic"))
        #expect(StubProtocol.lastBody.contains("name=\"ref_audio\"; filename=\"voice.wav\""))
    }

    @Test func generateSendsTextAndVoice() async throws {
        let audio = try await client(json: "RIFF").generate(text: "مرحبا", voiceID: "ab12", language: "Arabic")
        #expect(audio == Data("RIFF".utf8))
        #expect(StubProtocol.last?.url?.path == "/generate")
        #expect(StubProtocol.lastBody.contains("name=\"text\"\r\n\r\nمرحبا"))
        #expect(StubProtocol.lastBody.contains("name=\"profile_id\"\r\n\r\nab12"))
    }

    @Test func transcribeReturnsText() async throws {
        let text = try await client(json: #"{"text":"hello","segments":[]}"#).transcribe(audio: Data("WAV".utf8))
        #expect(text == "hello")
        #expect(StubProtocol.last?.url?.path == "/transcribe")
        #expect(StubProtocol.lastBody.contains("name=\"audio\"; filename=\"audio.wav\""))
    }

    @Test func listsHistoryWithMissingFields() async throws {
        let json = #"[{"id":"t1","text":null,"profile_id":null,"audio_path":"t1.wav","created_at":10,"starred":1,"mode":"clone"}]"#
        let takes = try await client(json: json).history()
        #expect(takes == [Take(id: "t1", text: nil, profileID: nil, audioPath: "t1.wav", createdAt: 10, isStarred: true)])
        #expect(StubProtocol.last?.url?.path == "/history")
    }

    @Test func takeAudioComesFromTheAudioFolder() async throws {
        _ = try await client(json: "RIFF").takeAudio(path: "t1.wav")
        #expect(StubProtocol.last?.url?.path == "/audio/t1.wav")
        #expect(StubProtocol.last?.value(forHTTPHeaderField: "x-omnivoice-pin") == "123456")
    }

    @Test func starsATake() async throws {
        try await client(json: "{}").setStarred(true, takeID: "t1")
        #expect(StubProtocol.last?.httpMethod == "PUT")
        #expect(StubProtocol.last?.url?.path == "/history/t1/starred")
        #expect(StubProtocol.lastBody == #"{"starred":true}"#)
    }

    @Test func deletesATakeAndAVoice() async throws {
        let api = try client(json: "{}")
        try await api.deleteTake(id: "t1")
        #expect(StubProtocol.last?.httpMethod == "DELETE")
        #expect(StubProtocol.last?.url?.path == "/history/t1")
        try await api.deleteVoice(id: "ab12")
        #expect(StubProtocol.last?.url?.path == "/profiles/ab12")
    }

    @Test func renamesAVoice() async throws {
        try await client(json: "{}").renameVoice(id: "ab12", to: "Huda")
        #expect(StubProtocol.last?.httpMethod == "PUT")
        #expect(StubProtocol.last?.url?.path == "/profiles/ab12")
        #expect(StubProtocol.lastBody == #"{"name":"Huda"}"#)
    }

    @Test func designsAVoiceFromTheChosenTraits() async throws {
        let api = try client(json: "{}")
        let design = VoiceDesign(gender: "female", age: "Auto", pitch: "low pitch", style: "Auto", accent: "Auto")
        try await api.designVoice(name: "Nora", language: "English", design: design)
        #expect(StubProtocol.lastBody.contains("name=\"kind\"\r\n\r\ndesign"))
        #expect(StubProtocol.lastBody.contains("name=\"instruct\"\r\n\r\nfemale, low pitch\r\n"))
        #expect(StubProtocol.lastBody.contains(#""Gender":"female""#))
        #expect(StubProtocol.lastBody.contains(#""Age":"Auto""#))
        #expect(!design.isEmpty)
        #expect(VoiceDesign().isEmpty)
    }

    @Test func importedFileKeepsItsExtension() async throws {
        try await client(json: "{}").createVoice(name: "A", language: "Auto", audio: Data(), fileExtension: "M4A")
        #expect(StubProtocol.lastBody.contains("filename=\"voice.m4a\""))
    }

    @Test func generateSendsSpeed() async throws {
        _ = try await client(json: "RIFF").generate(text: "hi", voiceID: "ab12", language: "Auto", speed: 1.5)
        #expect(StubProtocol.lastBody.contains("name=\"speed\"\r\n\r\n1.50"))
    }

    @Test func voiceAudioUsesProfilePath() async throws {
        _ = try await client(json: "RIFF").voiceAudio(id: "ab12")
        #expect(StubProtocol.last?.url?.path == "/profiles/ab12/audio")
    }

    @Test func parsesShareLinkWithAndWithoutPin() {
        let withPin = APIClient.parseShareLink("http://192.168.1.5:3901/?pin=654321")
        #expect(withPin == APIClient.ShareLink(address: "http://192.168.1.5:3901", pin: "654321"))

        let arabicPin = APIClient.parseShareLink("http://١٩٢.١٦٨.١.٥:3901/?pin=١٢٣٤٥٦")
        #expect(arabicPin == APIClient.ShareLink(address: "http://192.168.1.5:3901", pin: "123456"))

        let withoutPin = APIClient.parseShareLink("192.168.1.5")
        #expect(withoutPin == APIClient.ShareLink(address: "http://192.168.1.5:3901", pin: nil))

        #expect(APIClient.parseShareLink("not a url") == nil)
    }

    @Test func transcribeUsesImportedFileExtensionAndMimeType() async throws {
        _ = try await client(json: #"{"text":"hi"}"#).transcribe(audio: Data("M4A".utf8), fileExtension: "M4A")
        #expect(StubProtocol.lastBody.contains("filename=\"audio.m4a\""))
        #expect(StubProtocol.lastBody.contains("Content-Type: audio/mp4"))
    }

    @Test @MainActor func audioCacheStoresRetrievesAndClearsOnDisconnect() {
        let model = AppModel()
        let sample = Data("WAV".utf8)
        model.storeAudio(sample, forKey: "voice:1")
        #expect(model.cachedAudio(forKey: "voice:1") == sample)

        model.removeCachedAudio(forKey: "voice:1")
        #expect(model.cachedAudio(forKey: "voice:1") == nil)

        model.storeAudio(sample, forKey: "take:2")
        model.disconnect()
        #expect(model.cachedAudio(forKey: "take:2") == nil)
    }

    @Test @MainActor func speakHandoffUpdatesDraftAndSelectsSpeakTab() {
        let model = AppModel()
        model.selectedTab = .voices
        model.speak(text: "Hello world", voiceID: "v1")
        #expect(model.selectedTab == .speak)
        #expect(model.draftText == "Hello world")
        #expect(model.draftVoiceID == "v1")
    }

    @Test @MainActor func dictationHistoryRecordsDeduplicatesAndDeletes() {
        let model = AppModel()
        model.clearDictations()
        model.recordDictation("First note")
        model.recordDictation("First note")
        model.recordDictation("Second note")
        #expect(model.dictations.count == 2)
        #expect(model.dictations.first?.text == "Second note")

        if let id = model.dictations.first?.id {
            model.deleteDictation(id: id)
        }
        #expect(model.dictations.count == 1)
        #expect(model.dictations.first?.text == "First note")
        model.clearDictations()
        #expect(model.dictations.isEmpty)
    }

    @Test func voiceDesignPresetsAndRandomAreNonEmpty() {
        for preset in VoiceDesign.presets {
            #expect(!preset.design.isEmpty)
            #expect(!preset.design.selectedTraits.isEmpty)
        }
        let random = VoiceDesign.random()
        #expect(!random.isEmpty)
    }

    @Test func voiceKindHelpersDistinguishDesignedAndCloned() {
        let designed = Voice(id: "1", name: "A", language: "English", kind: "design")
        let cloned = Voice(id: "2", name: "B", language: "Arabic", kind: "clone")
        #expect(designed.isDesigned)
        #expect(!cloned.isDesigned)
        #expect(designed.kindSymbol == "slider.horizontal.3")
        #expect(cloned.kindSymbol == "waveform")
    }
}
