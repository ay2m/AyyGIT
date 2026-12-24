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

    @Test func accessKeyIsSentAsBearerToken() async throws {
        _ = try await client(pin: "0a1b2c3d4e5f").voices()
        #expect(StubProtocol.last?.value(forHTTPHeaderField: "Authorization") == "Bearer 0a1b2c3d4e5f")
    }

    @Test func digitPinIsNotSentAsBearerToken() async throws {
        _ = try await client(pin: "123456").voices()
        #expect(StubProtocol.last?.value(forHTTPHeaderField: "Authorization") == nil)
    }

    @Test(arguments: [
        ("127.0.0.1:3900", true), ("localhost:3900", true), ("http://[::1]:3900", true),
        ("192.168.1.5", false), ("100.76.77.57", false), ("studio.local", false),
    ])
    func managingIsOnlyOfferedOnTheServerComputer(address: String, expected: Bool) throws {
        #expect(try APIClient(address: address, pin: "123456").canManage == expected)
    }

    @Test func integratedServerKeepsManagingOverTheNetwork() throws {
        #expect(try APIClient(address: "192.168.1.5", pin: "", backend: .integrated).canManage)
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
        let merged = Voice(id: "3", name: "C", language: "ar", kind: "merged")
        #expect(designed.isDesigned)
        #expect(!cloned.isDesigned)
        #expect(merged.isMerged)
        #expect(designed.kindSymbol == "slider.horizontal.3")
        #expect(cloned.kindSymbol == "waveform")
        #expect(merged.kindSymbol == "arrow.triangle.merge")
    }

    @Test func generateSendsStudioOptionsWhenProvided() async throws {
        let options = GenerationOptions(
            speed: 1.25,
            effectPreset: "podcast",
            denoise: false,
            postprocess: true,
            pronounce: true,
            numSteps: 24,
            instruct: "warm narrator",
            seed: 42
        )
        _ = try await client(json: "RIFF").generate(
            text: "Hello",
            voiceID: "v1",
            language: "English",
            options: options
        )
        #expect(StubProtocol.lastBody.contains("name=\"effect_preset\"\r\n\r\npodcast"))
        #expect(StubProtocol.lastBody.contains("name=\"denoise\"\r\n\r\nfalse"))
        #expect(StubProtocol.lastBody.contains("name=\"num_step\"\r\n\r\n24"))
        #expect(StubProtocol.lastBody.contains("name=\"instruct\"\r\n\r\nwarm narrator"))
        #expect(StubProtocol.lastBody.contains("name=\"seed\"\r\n\r\n42"))
    }

    @Test func integratedBackendListsAndSynthesizesVoices() async throws {
        StubProtocol.handler = { _ in
            (200, Data(#"{"total":1,"voices":[{"id":"m1","name":"Layla","language":"ar","voice_type":"merged","quality_score":92.5}]}"#.utf8))
        }
        let cfg = URLSessionConfiguration.ephemeral
        cfg.protocolClasses = [StubProtocol.self]
        let api = try APIClient(address: "192.168.1.5", pin: "", backend: .integrated, session: URLSession(configuration: cfg))
        #expect(api.baseURL.absoluteString == "http://192.168.1.5:8000")

        let voices = try await api.voices()
        #expect(voices.count == 1)
        #expect(voices.first?.isMerged == true)
        #expect(voices.first?.qualityScore == 92.5)
        #expect(StubProtocol.last?.url?.path == "/voices")

        StubProtocol.handler = { _ in (200, Data("RIFF".utf8)) }
        let wav = try await api.generate(text: "مرحبا", voiceID: "m1", language: "Arabic")
        #expect(wav == Data("RIFF".utf8))
        #expect(StubProtocol.last?.url?.path == "/synthesis/voice")
        #expect(StubProtocol.last?.url?.query?.contains("voice_id=m1") == true)
    }

    @Test func integratedBackendMergesVoicesAndRunsConversation() async throws {
        StubProtocol.handler = { _ in (200, Data("{}".utf8)) }
        let cfg = URLSessionConfiguration.ephemeral
        cfg.protocolClasses = [StubProtocol.self]
        let api = try APIClient(address: "192.168.1.5:8000", pin: "", backend: .integrated, session: URLSession(configuration: cfg))

        try await api.mergeVoices(voiceIDs: ["v1", "v2"], weights: [0.6, 0.4], name: "Hybrid", language: "Arabic")
        #expect(StubProtocol.last?.httpMethod == "POST")
        #expect(StubProtocol.last?.url?.path == "/voices/merge")
        #expect(StubProtocol.last?.url?.query?.contains("name=Hybrid") == true)

        StubProtocol.handler = { _ in
            (200, Data(#"{"user_input":"مرحبا","intent":"greeting","bot_response":"أهلاً بك!","duration":1.2}"#.utf8))
        }
        let reply = try await api.conversation(audio: Data("WAV".utf8), language: .arabic)
        #expect(reply.userInput == "مرحبا")
        #expect(reply.botResponse == "أهلاً بك!")
        #expect(reply.intent == "greeting")
    }

    @Test func studioToolsDecodeArchetypesPronunciationWatermarkAndSysInfo() async throws {
        let archJSON = #"{"total":1,"items":[{"id":"a1","name":"Narrator","icon":"🎙️","instruct":"male, low pitch","language":"English","featured":true}]}"#
        let archetypes = try await client(json: archJSON).archetypes(featuredOnly: true)
        #expect(archetypes.first?.id == "a1")
        #expect(StubProtocol.last?.url?.path == "/archetypes")

        let pronJSON = #"[{"id":"p1","term":"AyyGit","replacement":"Eye Git","type":"respelling","language":"*","enabled":1}]"#
        let rules = try await client(json: pronJSON).pronunciationEntries()
        #expect(rules.first?.term == "AyyGit")
        #expect(rules.first?.enabled == true)

        let wmJSON = #"{"is_watermarked":true,"confidence":0.94,"is_omnivoice":true,"source":"VoiceStudio","message_bits":"1010"}"#
        let wm = try await client(json: wmJSON).detectWatermark(audio: Data("WAV".utf8))
        #expect(wm.isWatermarked)
        #expect(wm.confidence == 0.94)

        let sysJSON = #"{"cpu":18.5,"ram":12.4,"total_ram":32.0,"vram":4.2,"gpu_active":true}"#
        let info = try await client(json: sysJSON).sysInfo()
        #expect(info.gpuActive)
        #expect(info.totalRAM == 32.0)
    }

    @Test func voiceDesignAppliesDescribedTraits() {
        var design = VoiceDesign()
        let described = DescribedVoice(
            attrs: ["Gender": "female", "Age": "elderly", "Pitch": "low pitch", "EnglishAccent": "british accent"],
            instruct: "female, elderly, low pitch, british accent",
            unmatched: []
        )
        design.apply(described: described)
        #expect(design.gender == "female")
        #expect(design.age == "elderly")
        #expect(design.pitch == "low pitch")
        #expect(design.accent == "british accent")
    }

    @Test func audioBlenderProducesValidNormalizedWAV() throws {
        let wavA = AudioBlender.encodePCM16WAV(samples: Array(repeating: 0.4, count: 1200), sampleRate: 24_000)
        let wavB = AudioBlender.encodePCM16WAV(samples: Array(repeating: 0.2, count: 1600), sampleRate: 24_000)
        let blended = try AudioBlender.blendWAV(clips: [(wavA, 0.5), (wavB, 0.5)], sampleRate: 24_000)
        #expect(blended.prefix(4) == Data("RIFF".utf8))
        #expect(blended.count > 44)
    }
}
