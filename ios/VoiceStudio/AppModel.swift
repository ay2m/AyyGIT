import Foundation
import Observation
import Security

/// Connection settings, shared audio playback, cache, and cross-tab state for AyyGit.
@MainActor @Observable
final class AppModel {
    var address = UserDefaults.standard.string(forKey: Keys.address) ?? ""
    var pin = Keychain.read() ?? ""
    var backendPreference: BackendPreference = BackendPreference(rawValue: UserDefaults.standard.string(forKey: Keys.backendPreference) ?? "") ?? .auto {
        didSet { UserDefaults.standard.set(backendPreference.rawValue, forKey: Keys.backendPreference) }
    }

    private(set) var client: APIClient?
    private(set) var voices: [Voice] = []
    private(set) var effectPresets: [EffectPreset] = EffectPreset.defaults
    private(set) var isConnecting = false
    var errorMessage: String?

    /// Shared audio player coordinated across all tabs.
    let player = Player()

    /// Active tab, synced to UserDefaults.
    var selectedTab: AppTab = AppTab(rawValue: UserDefaults.standard.string(forKey: Keys.tab) ?? "") ?? .voices {
        didSet { UserDefaults.standard.set(selectedTab.rawValue, forKey: Keys.tab) }
    }

    /// Speak composer state shared so Voices, History, and Dictate can hand off into Speak.
    var draftText = ""
    var draftVoiceID: String? = UserDefaults.standard.string(forKey: Keys.speakVoiceID) {
        didSet { UserDefaults.standard.set(draftVoiceID, forKey: Keys.speakVoiceID) }
    }
    var draftLanguage: SpeechLanguage = SpeechLanguage(rawValue: UserDefaults.standard.string(forKey: Keys.speakLanguage) ?? "") ?? .auto {
        didSet { UserDefaults.standard.set(draftLanguage.rawValue, forKey: Keys.speakLanguage) }
    }
    var draftSpeed: Double = {
        let saved = UserDefaults.standard.double(forKey: Keys.speakSpeed)
        return (0.5...2.0).contains(saved) ? saved : 1.0
    }() {
        didSet { UserDefaults.standard.set(draftSpeed, forKey: Keys.speakSpeed) }
    }
    var draftEffectPreset: String = UserDefaults.standard.string(forKey: Keys.speakEffectPreset) ?? "broadcast" {
        didSet { UserDefaults.standard.set(draftEffectPreset, forKey: Keys.speakEffectPreset) }
    }
    var draftDenoise: Bool = {
        UserDefaults.standard.object(forKey: Keys.speakDenoise) as? Bool ?? true
    }() {
        didSet { UserDefaults.standard.set(draftDenoise, forKey: Keys.speakDenoise) }
    }
    var draftPostprocess: Bool = {
        UserDefaults.standard.object(forKey: Keys.speakPostprocess) as? Bool ?? true
    }() {
        didSet { UserDefaults.standard.set(draftPostprocess, forKey: Keys.speakPostprocess) }
    }
    var draftPronounce: Bool = {
        UserDefaults.standard.object(forKey: Keys.speakPronounce) as? Bool ?? true
    }() {
        didSet { UserDefaults.standard.set(draftPronounce, forKey: Keys.speakPronounce) }
    }
    var draftNumSteps: Int = {
        let saved = UserDefaults.standard.integer(forKey: Keys.speakNumSteps)
        return (8...32).contains(saved) ? saved : 16
    }() {
        didSet { UserDefaults.standard.set(draftNumSteps, forKey: Keys.speakNumSteps) }
    }
    var draftInstruct = ""
    var draftSeedText = ""

    /// Incremented whenever a new take is generated so History refreshes automatically.
    private(set) var historyRefreshToken = 0

    /// Recently used server addresses for one-tap reconnecting.
    private(set) var recentAddresses: [String] = UserDefaults.standard.stringArray(forKey: Keys.recentAddresses) ?? []

    /// Locally kept dictation transcripts so recording again doesn't lose previous text.
    private(set) var dictations: [DictationEntry] = AppModel.loadDictations()

    /// Conversation turns for the Studio AI Voice Chat.
    var conversationTurns: [ConversationTurn] = []

    // MARK: - Hackrouter AI

    var hackrouterAPIKey: String = Keychain.read(account: Keychain.hackrouterAccount) ?? "" {
        didSet {
            let trimmed = hackrouterAPIKey.trimmingCharacters(in: .whitespacesAndNewlines)
            if trimmed.isEmpty {
                Keychain.delete(account: Keychain.hackrouterAccount)
            } else {
                Keychain.write(trimmed, account: Keychain.hackrouterAccount)
            }
            if trimmed != oldValue.trimmingCharacters(in: .whitespacesAndNewlines) {
                hackrouterAccount = nil
            }
        }
    }

    var hackrouterModelID: String = UserDefaults.standard.string(forKey: Keys.hackrouterModelID) ?? HackrouterClient.defaultModelID {
        didSet { UserDefaults.standard.set(hackrouterModelID, forKey: Keys.hackrouterModelID) }
    }

    var hackrouterSystemPrompt: String = UserDefaults.standard.string(forKey: Keys.hackrouterSystemPrompt) ?? HackrouterClient.defaultSystemPrompt {
        didSet { UserDefaults.standard.set(hackrouterSystemPrompt, forKey: Keys.hackrouterSystemPrompt) }
    }

    var useHackrouterInConversation: Bool = {
        UserDefaults.standard.object(forKey: Keys.useHackrouterInConversation) as? Bool ?? true
    }() {
        didSet { UserDefaults.standard.set(useHackrouterInConversation, forKey: Keys.useHackrouterInConversation) }
    }

    private(set) var hackrouterModels: [HackrouterModel] = HackrouterModel.fallbackModels
    private(set) var hackrouterAccount: HackrouterAccount?

    var isHackrouterConfigured: Bool {
        !hackrouterAPIKey.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty
    }

    var shouldUseHackrouterForConversation: Bool {
        isHackrouterConfigured && useHackrouterInConversation
    }

    var hackrouterClient: HackrouterClient {
        HackrouterClient(apiKey: hackrouterAPIKey)
    }

    var selectedHackrouterModel: HackrouterModel? {
        hackrouterModels.first { $0.id == hackrouterModelID }
    }

    private var didAutoConnect = false
    private var audioCache: [String: Data] = [:]
    private var audioCacheOrder: [String] = []
    private let maxCachedClips = 25

    var connectedHost: String? {
        guard let url = client?.baseURL, let host = url.host else { return nil }
        if let port = url.port { return "\(host):\(port)" }
        return host
    }

    var canManage: Bool { client?.canManage ?? true }

    var backend: ServerBackend {
        client?.backend ?? .voiceStudio
    }

    /// Connects with the saved settings once per launch, so Disconnect stays disconnected.
    func autoConnect() async {
        guard !didAutoConnect else { return }
        didAutoConnect = true
        guard !address.isEmpty else { return }
        await connect()
    }

    func connect() async {
        isConnecting = true
        defer { isConnecting = false }
        do {
            if let parsed = APIClient.parseShareLink(address) {
                if let parsedPin = parsed.pin, pin.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty {
                    pin = parsedPin
                }
            }

            let candidates: [ServerBackend] = switch backendPreference {
            case .voiceStudio: [.voiceStudio]
            case .integrated: [.integrated]
            case .auto:
                // If user typed :8000 explicitly, try Integrated first; otherwise VoiceStudio first.
                address.contains(":8000") ? [.integrated, .voiceStudio] : [.voiceStudio, .integrated]
            }

            var lastError: Error?
            for kind in candidates {
                do {
                    let candidate = try APIClient(address: address, pin: pin, backend: kind)
                    let fetchedVoices = try await candidate.voices()
                    voices = fetchedVoices
                    client = candidate
                    errorMessage = nil
                    let cleanAddress = candidate.baseURL.absoluteString
                    address = cleanAddress
                    UserDefaults.standard.set(cleanAddress, forKey: Keys.address)
                    Keychain.write(pin)
                    rememberAddress(cleanAddress)
                    await loadCapabilities(for: candidate)
                    return
                } catch APIError.wrongPIN {
                    throw APIError.wrongPIN
                } catch APIError.badAddress {
                    throw APIError.badAddress
                } catch {
                    lastError = error
                }
            }
            if let lastError { throw lastError }
        } catch {
            errorMessage = error.localizedDescription
        }
    }

    private func loadCapabilities(for client: APIClient) async {
        guard client.backend == .voiceStudio else {
            effectPresets = []
            return
        }
        if let remote = try? await client.effectPresets(), !remote.isEmpty {
            effectPresets = remote
        } else {
            effectPresets = EffectPreset.defaults
        }
    }

    func refresh() async {
        guard let client else { return }
        do {
            voices = try await client.voices()
            errorMessage = nil
        } catch {
            errorMessage = error.localizedDescription
        }
    }

    func disconnect() {
        player.stop()
        clearAudioCache()
        client = nil
        voices = []
        conversationTurns = []
        errorMessage = nil
    }

    /// Pre-fills the Speak tab and switches straight to it.
    func speak(text: String? = nil, voiceID: String? = nil) {
        if let text { draftText = text }
        if let voiceID { draftVoiceID = voiceID }
        selectedTab = .speak
    }

    func noteTakeGenerated() {
        historyRefreshToken += 1
    }

    var currentGenerationOptions: GenerationOptions {
        GenerationOptions(
            speed: draftSpeed,
            effectPreset: draftEffectPreset,
            denoise: draftDenoise,
            postprocess: draftPostprocess,
            pronounce: draftPronounce,
            numSteps: draftNumSteps,
            instruct: draftInstruct,
            seed: Int(draftSeedText.asciiDigits.trimmingCharacters(in: .whitespacesAndNewlines))
        )
    }

    // MARK: - Audio Cache

    func cachedAudio(forKey key: String) -> Data? {
        guard let data = audioCache[key] else { return nil }
        if let index = audioCacheOrder.firstIndex(of: key) {
            audioCacheOrder.remove(at: index)
            audioCacheOrder.append(key)
        }
        return data
    }

    func storeAudio(_ data: Data, forKey key: String) {
        audioCache[key] = data
        if let index = audioCacheOrder.firstIndex(of: key) {
            audioCacheOrder.remove(at: index)
        }
        audioCacheOrder.append(key)
        while audioCacheOrder.count > maxCachedClips {
            let oldest = audioCacheOrder.removeFirst()
            audioCache.removeValue(forKey: oldest)
        }
    }

    func removeCachedAudio(forKey key: String) {
        audioCache.removeValue(forKey: key)
        audioCacheOrder.removeAll { $0 == key }
    }

    func clearAudioCache() {
        audioCache.removeAll()
        audioCacheOrder.removeAll()
    }

    // MARK: - Recent Servers

    func removeRecentAddress(_ value: String) {
        recentAddresses.removeAll { $0 == value }
        UserDefaults.standard.set(recentAddresses, forKey: Keys.recentAddresses)
    }

    private func rememberAddress(_ value: String) {
        recentAddresses.removeAll { $0 == value }
        recentAddresses.insert(value, at: 0)
        if recentAddresses.count > 5 {
            recentAddresses = Array(recentAddresses.prefix(5))
        }
        UserDefaults.standard.set(recentAddresses, forKey: Keys.recentAddresses)
    }

    // MARK: - Local Dictation History

    func recordDictation(_ text: String) {
        let trimmed = text.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmed.isEmpty else { return }
        if dictations.first?.text == trimmed { return }
        dictations.insert(DictationEntry(text: trimmed), at: 0)
        if dictations.count > 20 {
            dictations = Array(dictations.prefix(20))
        }
        persistDictations()
    }

    func deleteDictation(id: UUID) {
        dictations.removeAll { $0.id == id }
        persistDictations()
    }

    func clearDictations() {
        dictations.removeAll()
        persistDictations()
    }

    private func persistDictations() {
        if let encoded = try? JSONEncoder().encode(dictations) {
            UserDefaults.standard.set(encoded, forKey: Keys.dictations)
        }
    }

    private static func loadDictations() -> [DictationEntry] {
        guard let data = UserDefaults.standard.data(forKey: Keys.dictations),
              let entries = try? JSONDecoder().decode([DictationEntry].self, from: data)
        else { return [] }
        return entries
    }

    // MARK: - Hackrouter AI Actions

    func refreshHackrouterModels() async throws {
        let fetched = try await hackrouterClient.models()
        guard !fetched.isEmpty else { return }
        hackrouterModels = fetched
        if !fetched.contains(where: { $0.id == hackrouterModelID }), let first = fetched.first {
            hackrouterModelID = first.id
        }
    }

    @discardableResult
    func verifyHackrouterAccount() async throws -> HackrouterAccount {
        let account = try await hackrouterClient.account()
        hackrouterAccount = account
        return account
    }

    func resetHackrouterSystemPrompt() {
        hackrouterSystemPrompt = HackrouterClient.defaultSystemPrompt
    }

    private enum Keys {
        static let address = "address"
        static let tab = "tab"
        static let backendPreference = "backendPreference"
        static let speakVoiceID = "speak.voiceID"
        static let speakLanguage = "speak.language"
        static let speakSpeed = "speak.speed"
        static let speakEffectPreset = "speak.effectPreset"
        static let speakDenoise = "speak.denoise"
        static let speakPostprocess = "speak.postprocess"
        static let speakPronounce = "speak.pronounce"
        static let speakNumSteps = "speak.numSteps"
        static let recentAddresses = "recentAddresses"
        static let dictations = "dictations"
        static let hackrouterModelID = "hackrouter.modelID"
        static let hackrouterSystemPrompt = "hackrouter.systemPrompt"
        static let useHackrouterInConversation = "hackrouter.useInConversation"
    }
}

/// Stores sensitive credentials (server share PIN and hackrouter.ai API key) in the Keychain.
private enum Keychain {
    static let pinAccount = "pin"
    static let hackrouterAccount = "hackrouter_api_key"

    private static func query(account: String) -> [CFString: Any] {
        [kSecClass: kSecClassGenericPassword, kSecAttrService: "com.ay2m.voicestudio", kSecAttrAccount: account]
    }

    static func read(account: String = pinAccount) -> String? {
        var lookup = query(account: account)
        lookup[kSecReturnData] = true
        var result: CFTypeRef?
        guard SecItemCopyMatching(lookup as CFDictionary, &result) == errSecSuccess,
              let data = result as? Data else { return nil }
        return String(data: data, encoding: .utf8)
    }

    static func write(_ value: String, account: String = pinAccount) {
        let baseQuery = query(account: account)
        SecItemDelete(baseQuery as CFDictionary)
        var item = baseQuery
        item[kSecValueData] = Data(value.utf8)
        item[kSecAttrAccessible] = kSecAttrAccessibleWhenUnlockedThisDeviceOnly
        SecItemAdd(item as CFDictionary, nil)
    }

    static func delete(account: String) {
        SecItemDelete(query(account: account) as CFDictionary)
    }
}
