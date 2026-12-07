import Foundation
import Security
import CapitalCore

/// Battle.net API client credentials in the macOS Keychain.
///
/// * Stored as a generic password, accessible only when the Mac is unlocked
///   and never synchronised to other devices.
/// * Never written to the database, to logs or to UserDefaults; the engine
///   receives them per call and keeps only a short-lived access token.
enum CredentialStore {
    private static let service = "com.natsume911.AzerothCapital.battlenet"
    private static let account = "api-client"

    private struct Payload: Codable {
        let clientId: String
        let clientSecret: String
    }

    static func load() -> BattleNetCredentials? {
        let query: [String: Any] = [
            kSecClass as String: kSecClassGenericPassword,
            kSecAttrService as String: service,
            kSecAttrAccount as String: account,
            kSecReturnData as String: true,
            kSecMatchLimit as String: kSecMatchLimitOne,
        ]
        var item: CFTypeRef?
        guard SecItemCopyMatching(query as CFDictionary, &item) == errSecSuccess,
              let data = item as? Data,
              let payload = try? JSONDecoder().decode(Payload.self, from: data)
        else { return nil }
        return BattleNetCredentials(clientId: payload.clientId, clientSecret: payload.clientSecret)
    }

    @discardableResult
    static func save(clientId: String, clientSecret: String) -> Bool {
        guard let data = try? JSONEncoder().encode(Payload(clientId: clientId, clientSecret: clientSecret)) else { return false }
        delete()
        let attributes: [String: Any] = [
            kSecClass as String: kSecClassGenericPassword,
            kSecAttrService as String: service,
            kSecAttrAccount as String: account,
            kSecAttrLabel as String: "Azeroth Capital — Battle.net API",
            kSecAttrAccessible as String: kSecAttrAccessibleWhenUnlockedThisDeviceOnly,
            kSecAttrSynchronizable as String: false,
            kSecValueData as String: data,
        ]
        return SecItemAdd(attributes as CFDictionary, nil) == errSecSuccess
    }

    static func delete() {
        let query: [String: Any] = [
            kSecClass as String: kSecClassGenericPassword,
            kSecAttrService as String: service,
            kSecAttrAccount as String: account,
        ]
        SecItemDelete(query as CFDictionary)
    }

    static var hasCredentials: Bool { load() != nil }
}

/// Notification channel URLs (Discord webhook, ntfy.sh topic) in the
/// Keychain: whoever has a webhook URL can post to it, so it is treated as
/// a secret, like the API credentials.
enum ChannelStore {
    private static let service = "com.natsume911.AzerothCapital.notify"
    private static let account = "channels"

    static func load() -> [String] {
        let query: [String: Any] = [
            kSecClass as String: kSecClassGenericPassword,
            kSecAttrService as String: service,
            kSecAttrAccount as String: account,
            kSecReturnData as String: true,
            kSecMatchLimit as String: kSecMatchLimitOne,
        ]
        var item: CFTypeRef?
        guard SecItemCopyMatching(query as CFDictionary, &item) == errSecSuccess,
              let data = item as? Data,
              let urls = try? JSONDecoder().decode([String].self, from: data)
        else { return [] }
        return urls
    }

    @discardableResult
    static func save(_ urls: [String]) -> Bool {
        delete()
        let clean = urls.map { $0.trimmingCharacters(in: .whitespacesAndNewlines) }.filter { !$0.isEmpty }
        guard !clean.isEmpty, let data = try? JSONEncoder().encode(clean) else { return true }
        let attributes: [String: Any] = [
            kSecClass as String: kSecClassGenericPassword,
            kSecAttrService as String: service,
            kSecAttrAccount as String: account,
            kSecAttrLabel as String: "Azeroth Capital — notifications",
            kSecAttrAccessible as String: kSecAttrAccessibleWhenUnlockedThisDeviceOnly,
            kSecAttrSynchronizable as String: false,
            kSecValueData as String: data,
        ]
        return SecItemAdd(attributes as CFDictionary, nil) == errSecSuccess
    }

    static func delete() {
        let query: [String: Any] = [
            kSecClass as String: kSecClassGenericPassword,
            kSecAttrService as String: service,
            kSecAttrAccount as String: account,
        ]
        SecItemDelete(query as CFDictionary)
    }
}
