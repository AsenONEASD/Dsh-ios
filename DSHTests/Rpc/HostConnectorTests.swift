import XCTest
@testable import DSH

final class HostConnectorTests: XCTestCase {
    func testLanConnectorSendsCookieAndNoOrigin() async throws {
        let socket = FakeMuxSocket()
        socket.enqueue(#"{"type":"item","streamId":"1","value":{"type":"ready","clientId":"c1","host":{}}}"#)
        socket.enqueue(nil) // 关闭 socket，让 run 返回
        let connector = LanConnector(baseURL: URL(string: "http://192.168.1.5:3080/")!, cookieHeader: "dsh_session=abc", socket: { socket })
        let ready = HandshakeBox()
        try await connector.run { ready.set($0) }
        XCTAssertEqual(ready.value, EventsHandshake(clientId: "c1", hostHome: nil))
        XCTAssertEqual(socket.connectedURL?.absoluteString, "http://192.168.1.5:3080/api/remote.mux")
        XCTAssertEqual(socket.connectedHeaders?["Cookie"], "dsh_session=abc")
        XCTAssertNil(socket.connectedHeaders?["Origin"])
    }

    func testRelayConnectorSendsBearerAndNoCookie() async throws {
        let socket = FakeMuxSocket()
        socket.enqueue(#"{"type":"item","streamId":"1","value":{"type":"ready","clientId":"c2","host":{}}}"#)
        socket.enqueue(nil)
        let connector = RelayConnector(baseURL: URL(string: "https://192.168.1.5:3443/")!, token: "tok", socket: { socket })
        try await connector.run { _ in }
        XCTAssertEqual(socket.connectedURL?.absoluteString, "https://192.168.1.5:3443/api/remote.mux")
        XCTAssertEqual(socket.connectedHeaders?["Authorization"], "Bearer tok")
        XCTAssertNil(socket.connectedHeaders?["Cookie"])
    }

    func testSupervisorStopEndsConnectorAndClosesSocket() async throws {
        let socket = FakeMuxSocket()
        socket.enqueue(#"{"type":"item","streamId":"1","value":{"type":"ready","clientId":"c1","host":{}}}"#)
        let state = ConnectorRunState()
        let connector = ObservedLanConnector(
            baseURL: URL(string: "http://192.168.1.5:3080/")!,
            cookieHeader: "c=1",
            socket: socket,
            state: state
        )
        let supervisor = ConnectionSupervisor(
            connector: connector,
            backoff: BackoffPolicy(jitter: { 1.0 }),
            sleep: { _ in }
        )
        await supervisor.start()

        let readyDeadline = Date().addingTimeInterval(2)
        while !state.isReady && Date() < readyDeadline {
            try await Task.sleep(for: .milliseconds(10))
        }
        XCTAssertTrue(state.isReady)

        await supervisor.stop()

        let finishDeadline = Date().addingTimeInterval(2)
        while !state.isFinished && Date() < finishDeadline {
            try await Task.sleep(for: .milliseconds(10))
        }
        XCTAssertTrue(state.isFinished)
        XCTAssertGreaterThanOrEqual(socket.closeCalls, 1)
    }
}

private struct ObservedLanConnector: HostConnector {
    let baseURL: URL
    let cookieHeader: String
    let socket: FakeMuxSocket
    let state: ConnectorRunState

    func run(onReady: @escaping @Sendable (EventsHandshake) async -> Void) async throws {
        defer { state.markFinished() }
        let inner = LanConnector(baseURL: baseURL, cookieHeader: cookieHeader, socket: { socket })
        try await inner.run { handshake in
            await onReady(handshake)
            state.markReady()
        }
    }
}

private final class ConnectorRunState: @unchecked Sendable {
    private let lock = NSLock()
    private var ready = false
    private var finished = false

    var isReady: Bool { lock.withLock { ready } }
    var isFinished: Bool { lock.withLock { finished } }

    func markReady() { lock.withLock { ready = true } }
    func markFinished() { lock.withLock { finished = true } }
}

private final class HandshakeBox: @unchecked Sendable {
    private let lock = NSLock()
    private var stored: EventsHandshake?

    var value: EventsHandshake? {
        lock.withLock { stored }
    }

    func set(_ handshake: EventsHandshake) {
        lock.withLock { stored = handshake }
    }
}
