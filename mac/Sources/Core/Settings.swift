import Foundation
import Security
import SwiftUI

/// Anthropic API key (Keychain) + chosen model. The key is never written to
/// disk in the clear and never committed — it lives in the login Keychain.
@MainActor
final class SettingsStore: ObservableObject {
    @Published var hasAPIKey: Bool = false
    @Published var model: String {
        didSet { UserDefaults.standard.set(model, forKey: "detectionModel") }
    }

    init() {
        model = UserDefaults.standard.string(forKey: "detectionModel") ?? "claude-opus-4-8"
        hasAPIKey = Keychain.get(Self.keyAccount) != nil
    }

    private static let keyAccount = "anthropic-api-key"

    func apiKey() -> String? { Keychain.get(Self.keyAccount) }

    func setAPIKey(_ value: String) {
        let trimmed = value.trimmingCharacters(in: .whitespacesAndNewlines)
        if trimmed.isEmpty {
            Keychain.delete(Self.keyAccount)
            hasAPIKey = false
        } else {
            Keychain.set(trimmed, account: Self.keyAccount)
            hasAPIKey = true
        }
    }
}

/// Minimal generic-password Keychain wrapper.
enum Keychain {
    private static let service = "io.edidom.desktop"

    static func set(_ value: String, account: String) {
        let data = Data(value.utf8)
        let query: [String: Any] = [
            kSecClass as String: kSecClassGenericPassword,
            kSecAttrService as String: service,
            kSecAttrAccount as String: account,
        ]
        SecItemDelete(query as CFDictionary)
        var add = query
        add[kSecValueData as String] = data
        SecItemAdd(add as CFDictionary, nil)
    }

    static func get(_ account: String) -> String? {
        let query: [String: Any] = [
            kSecClass as String: kSecClassGenericPassword,
            kSecAttrService as String: service,
            kSecAttrAccount as String: account,
            kSecReturnData as String: true,
            kSecMatchLimit as String: kSecMatchLimitOne,
        ]
        var out: AnyObject?
        guard SecItemCopyMatching(query as CFDictionary, &out) == errSecSuccess,
              let data = out as? Data else { return nil }
        return String(data: data, encoding: .utf8)
    }

    static func delete(_ account: String) {
        let query: [String: Any] = [
            kSecClass as String: kSecClassGenericPassword,
            kSecAttrService as String: service,
            kSecAttrAccount as String: account,
        ]
        SecItemDelete(query as CFDictionary)
    }
}
