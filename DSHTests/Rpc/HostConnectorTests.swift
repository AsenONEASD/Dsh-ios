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
