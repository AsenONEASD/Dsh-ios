import Foundation

protocol HostConnector: Sendable {
    func run(onReady: @escaping @Sendable (EventsHandshake) async -> Void) async throws
}

struct LanConnector: HostConnector {
    let baseURL: URL
    let cookieHeader: String
    let socket: @Sendable () -> any MuxSocket

    func run(onReady: @escaping @Sendable (EventsHandshake) async -> Void) async throws {
        let connection = MuxConnection(
            socket: socket(),
            baseURL: baseURL,
            headers: { ["Cookie": cookieHeader] }
        )
        let handshake = try await connection.connectAndOpenEvents()
        await onReady(handshake)
        await connection.waitUntilClosed()
    }
}

struct RelayConnector: HostConnector {
    let baseURL: URL
    let token: String
    let socket: @Sendable () -> any MuxSocket

    func run(onReady: @escaping @Sendable (EventsHandshake) async -> Void) async throws {
        let connection = MuxConnection(
            socket: socket(),
            baseURL: baseURL,
            headers: { ["Authorization": "Bearer \(token)"] }
        )
        let handshake = try await connection.connectAndOpenEvents()
        await onReady(handshake)
        await connection.waitUntilClosed()
    }
}
