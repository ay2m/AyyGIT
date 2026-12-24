import Foundation
import Observation
import Security

/// Connection settings and the voice list shared by every screen.
@MainActor @Observable
final class AppModel {
    var address = UserDefaults.standard.string(forKey: "address") ?? ""
    var pin = Keychain.read() ?? ""
    private(set) var client: APIClient?
    private(set) var voices: [Voice] = []
    private(set) var isConnecting = false
    var errorMessage: String?
    private var didAutoConnect = false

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
            let candidate = try APIClient(address: address, pin: pin)
            voices = try await candidate.voices()
            client = candidate
            errorMessage = nil
            UserDefaults.standard.set(address, forKey: "address")
            Keychain.write(pin)
        } catch {
            errorMessage = error.localizedDescription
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
        client = nil
        voices = []
        errorMessage = nil
    }
}

/// Stores the share PIN, which is a password for the server.
private enum Keychain {
    private static var query: [CFString: Any] {
        [kSecClass: kSecClassGenericPassword, kSecAttrService: "com.ay2m.voicestudio", kSecAttrAccount: "pin"]
    }

    static func read() -> String? {
        var lookup = query
        lookup[kSecReturnData] = true
        var result: CFTypeRef?
        guard SecItemCopyMatching(lookup as CFDictionary, &result) == errSecSuccess,
              let data = result as? Data else { return nil }
        return String(data: data, encoding: .utf8)
    }

    static func write(_ pin: String) {
        SecItemDelete(query as CFDictionary)
        var item = query
        item[kSecValueData] = Data(pin.utf8)
        item[kSecAttrAccessible] = kSecAttrAccessibleWhenUnlockedThisDeviceOnly
        SecItemAdd(item as CFDictionary, nil)
    }
}
