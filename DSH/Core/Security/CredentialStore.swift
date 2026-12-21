import Foundation
import Security

struct HostCredentials: Codable, Equatable, Sendable {
    let hostId: UUID
    var cookieHeader: String?
    var relayToken: String?
    var deviceId: String?
    var fingerprint: String?
    var expiresAt: Int64?
}

protocol CredentialStoring: Sendable {
    func save(_ credentials: HostCredentials) throws
    func load(hostId: UUID) throws -> HostCredentials?
    func delete(hostId: UUID) throws
}

final class KeychainCredentialStore: CredentialStoring, Sendable {
    struct KeychainError: Error, Equatable, Sendable {
        let status: OSStatus
    }

    private let service: String

    init(service: String = "com.asenoneasd.dsh.credentials") {
        self.service = service
    }

    func save(_ credentials: HostCredentials) throws {
        let data = try JSONEncoder().encode(credentials)
        let query = baseQuery(hostId: credentials.hostId)

        let deleteStatus = SecItemDelete(query as CFDictionary)
        guard deleteStatus == errSecSuccess || deleteStatus == errSecItemNotFound else {
            throw KeychainError(status: deleteStatus)
        }

        var item = query
        item[kSecValueData as String] = data
        item[kSecAttrAccessible as String] = kSecAttrAccessibleAfterFirstUnlockThisDeviceOnly

        let addStatus = SecItemAdd(item as CFDictionary, nil)
        guard addStatus == errSecSuccess else {
            throw KeychainError(status: addStatus)
        }
    }

    func load(hostId: UUID) throws -> HostCredentials? {
        var query = baseQuery(hostId: hostId)
        query[kSecReturnData as String] = true
        query[kSecMatchLimit as String] = kSecMatchLimitOne

        var item: CFTypeRef?
        let status = SecItemCopyMatching(query as CFDictionary, &item)
        if status == errSecItemNotFound {
            return nil
        }
        guard status == errSecSuccess else {
            throw KeychainError(status: status)
        }
        guard let data = item as? Data else {
            throw KeychainError(status: errSecInternalError)
        }
        return try JSONDecoder().decode(HostCredentials.self, from: data)
    }

    func delete(hostId: UUID) throws {
        let status = SecItemDelete(baseQuery(hostId: hostId) as CFDictionary)
        guard status == errSecSuccess || status == errSecItemNotFound else {
            throw KeychainError(status: status)
        }
    }

    private func baseQuery(hostId: UUID) -> [String: Any] {
        [
            kSecClass as String: kSecClassGenericPassword,
            kSecAttrService as String: service,
            kSecAttrAccount as String: hostId.uuidString,
        ]
    }
}
