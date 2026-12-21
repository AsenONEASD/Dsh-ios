import Foundation

struct HostProfile: Identifiable, Codable, Equatable, Sendable {
    enum Connection: Codable, Equatable, Sendable {
        case lan(baseURL: URL)
        case relay(baseURL: URL, fingerprint: String?)
    }

    let id: UUID
    var name: String
    var connection: Connection
    var lastSeenAt: Date?

    init(
        id: UUID = UUID(),
        name: String,
        connection: Connection,
        lastSeenAt: Date? = nil
    ) {
        self.id = id
        self.name = name
        self.connection = connection
        self.lastSeenAt = lastSeenAt
    }
}
