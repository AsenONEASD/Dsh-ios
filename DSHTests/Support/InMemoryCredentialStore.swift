import Foundation
@testable import DSH

final class InMemoryCredentialStore: CredentialStoring, @unchecked Sendable {
    private let lock = NSLock()
    private var credentials: [UUID: HostCredentials] = [:]

    func save(_ credentials: HostCredentials) throws {
        lock.lock()
        defer { lock.unlock() }
        self.credentials[credentials.hostId] = credentials
    }

    func load(hostId: UUID) throws -> HostCredentials? {
        lock.lock()
        defer { lock.unlock() }
        return credentials[hostId]
    }

    func delete(hostId: UUID) throws {
        lock.lock()
        defer { lock.unlock() }
        credentials[hostId] = nil
    }
}
