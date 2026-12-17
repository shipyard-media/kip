import Foundation
#if canImport(Security)
import Security
#endif

/// Keeps the agent's address in UserDefaults and its token in the Keychain.
public struct AddressStore: Sendable {
    public static let shared = AddressStore()

    private let service = "com.toddw.Kip.agent"
    private let urlKey = "agentURL"

    public init() {}

    public func load() -> AgentAddress? {
        guard let text = UserDefaults.standard.string(forKey: urlKey),
              let url = URL(string: text),
              let token = readToken()
        else { return nil }
        return AgentAddress(url: url, token: token)
    }

    public func save(_ address: AgentAddress) {
        UserDefaults.standard.set(address.url.absoluteString, forKey: urlKey)
        writeToken(address.token)
    }

    public func clear() {
        UserDefaults.standard.removeObject(forKey: urlKey)
        deleteToken()
    }

    /// The address shown in Settings after you disconnect, so you needn't type it again.
    public var lastURL: String? {
        UserDefaults.standard.string(forKey: urlKey)
    }

    #if canImport(Security)
    private var query: [String: Any] {
        [
            kSecClass as String: kSecClassGenericPassword,
            kSecAttrService as String: service,
            kSecAttrAccount as String: "token",
        ]
    }

    private func readToken() -> String? {
        var q = query
        q[kSecReturnData as String] = true
        q[kSecMatchLimit as String] = kSecMatchLimitOne
        var out: CFTypeRef?
        guard SecItemCopyMatching(q as CFDictionary, &out) == errSecSuccess,
              let data = out as? Data
        else { return nil }
        return String(data: data, encoding: .utf8)
    }

    private func writeToken(_ token: String) {
        deleteToken()
        var q = query
        q[kSecValueData as String] = Data(token.utf8)
        q[kSecAttrAccessible as String] = kSecAttrAccessibleAfterFirstUnlockThisDeviceOnly
        SecItemAdd(q as CFDictionary, nil)
    }

    private func deleteToken() {
        SecItemDelete(query as CFDictionary)
    }
    #else
    private func readToken() -> String? { nil }
    private func writeToken(_ token: String) {}
    private func deleteToken() {}
    #endif
}
