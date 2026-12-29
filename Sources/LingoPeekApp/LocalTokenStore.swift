import Foundation
import Security

protocol ServiceCredentials: Sendable {
    func read(for account: String) async throws -> String?
    func write(_ value: String, for account: String) async throws
    func remove(for account: String) async throws
}

enum CredentialError: Error {
    case unavailable
    case invalidValue
    case missing
    case busy
}

/// SecItem calls can block while the login keychain is locked. Keep them off the
/// main actor and out of the selection poller.
actor LocalTokenStore: ServiceCredentials {
    private let service: String

    init(bundleID: String) {
        service = bundleID + ".ai-service"
    }

    private func query(_ account: String) -> [String: Any] {
        [
            kSecClass as String: kSecClassGenericPassword,
            kSecAttrService as String: service,
            kSecAttrAccount as String: account
        ]
    }

    func read(for account: String) throws -> String? {
        var query = query(account)
        query[kSecMatchLimit as String] = kSecMatchLimitOne
        query[kSecReturnData as String] = true
        var result: CFTypeRef?
        let status = SecItemCopyMatching(query as CFDictionary, &result)
        if status == errSecItemNotFound { return nil }
        guard status == errSecSuccess, let data = result as? Data else { throw CredentialError.unavailable }
        guard let value = String(data: data, encoding: .utf8), !value.isEmpty else { throw CredentialError.invalidValue }
        return value
    }

    func write(_ value: String, for account: String) throws {
        guard !value.isEmpty else { throw CredentialError.invalidValue }
        var query = query(account)
        let values = [kSecValueData as String: Data(value.utf8)]
        let status = SecItemUpdate(query as CFDictionary, values as CFDictionary)
        if status == errSecItemNotFound {
            query[kSecValueData as String] = Data(value.utf8)
            query[kSecAttrLabel as String] = "LingoPeek · AI 服务"
            guard SecItemAdd(query as CFDictionary, nil) == errSecSuccess else { throw CredentialError.unavailable }
        } else if status != errSecSuccess {
            throw CredentialError.unavailable
        }
    }

    func remove(for account: String) throws {
        let status = SecItemDelete(query(account) as CFDictionary)
        guard status == errSecSuccess || status == errSecItemNotFound else { throw CredentialError.unavailable }
    }
}

/// Only used in isolated UI tests and the offline preview. No keychain access.
actor TemporaryServiceCredentials: ServiceCredentials {
    private var items: [String: String] = [:]
    func read(for account: String) -> String? { items[account] }
    func write(_ value: String, for account: String) { items[account] = value }
    func remove(for account: String) { items[account] = nil }
}
