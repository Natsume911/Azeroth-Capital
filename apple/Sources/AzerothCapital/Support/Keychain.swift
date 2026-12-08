import Foundation
import Security
import CapitalCore

/// Writes a generic password: updates the item when it is there, adds it
/// otherwise. The old value is never deleted first, so a write that fails
/// (the Keychain locked, a permission prompt denied) leaves it as it was.
private func keychainWrite(service: String, account: String, label: String, data: Data) -> Bool {
    let query: [String: Any] = [
        kSecClass as String: kSecClassGenericPassword,
        kSecAttrService as String: service,
        kSecAttrAccount as String: account,
    ]
    let updated = SecItemUpdate(query as CFDictionary, [kSecValueData as String: data] as CFDictionary)
    if updated == errSecSuccess { return true }
    guard updated == errSecItemNotFound else { return false }
    var item = query
    item[kSecAttrLabel as String] = label
    item[kSecAttrAccessible as String] = kSecAttrAccessibleWhenUnlockedThisDeviceOnly
    item[kSecAttrSynchronizable as String] = false
    item[kSecValueData as String] = data
    return SecItemAdd(item as CFDictionary, nil) == errSecSuccess
}

/// Battle.net API client credentials in the macOS Keychain.
///
/// * A generic password in the login keychain, never synchronised to other
///   devices; readable while the keychain is unlocked, by this app (the
///   item's access list trusts the app's signature).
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
        return keychainWrite(service: service, account: account, label: "Azeroth Capital — Battle.net API", data: data)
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
        let clean = urls.map { $0.trimmingCharacters(in: .whitespacesAndNewlines) }.filter { !$0.isEmpty }
        // No channel left: the item goes.
        guard !clean.isEmpty else {
            delete()
            return true
        }
        guard let data = try? JSONEncoder().encode(clean) else { return false }
        return keychainWrite(service: service, account: account, label: "Azeroth Capital — notifications", data: data)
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
