import XCTest
@testable import DSH

final class MuxConnectionTests: XCTestCase {
    private func makeConnection(_ socket: FakeMuxSocket, baseURL: String = "http://192.168.1.5:3080/") -> MuxConnection {
        MuxConnection(socket: socket, baseURL: URL(string: baseURL)!, headers: { ["Cookie": "c=1"] })
    }

    func testConnectOpensEventsAndParsesReadyAsFirstFrame() async throws {
        let socket = FakeMuxSocket()
        socket.enqueue(readyFrame(clientId: "cid-1", streamId: "1"))
        let handshake = try await makeConnection(socket).connectAndOpenEvents()
        XCTAssertEqual(handshake, EventsHandshake(clientId: "cid-1", hostHome: "/home/u"))
        let sent = try XCTUnwrap(JSONSerialization.jsonObject(with: Data(socket.sentTexts[0].utf8)) as? [String: Any])
        XCTAssertEqual(sent["type"] as? String, "open")
        XCTAssertEqual(sent["streamId"] as? String, "1")
        XCTAssertEqual(sent["endpoint"] as? String, "$events")
    }

    func testNonReadyFirstFrameIsInvalidFrame() async {
        let socket = FakeMuxSocket()
        socket.enqueue(#"{"type":"item","streamId":"1","value":{"type":"emit","event":"x","args":[]}}"#)
        do { _ = try await makeConnection(socket).connectAndOpenEvents(readyTimeout: .milliseconds(80)); XCTFail() }
        catch { XCTAssertEqual(error as? MuxError, .invalidFrame) }
        XCTAssertGreaterThanOrEqual(socket.closeCalls, 1)
    }

    func testWaitUntilClosedReturnsOnCancellationAndClosesSocket() async throws {
        let socket = FakeMuxSocket()
        socket.enqueue(readyFrame(clientId: "cid-1", streamId: "1"))
        let connection = makeConnection(socket)
        _ = try await connection.connectAndOpenEvents()
        let waiter = Task { await connection.waitUntilClosed() }
        try await Task.sleep(for: .milliseconds(30))
        waiter.cancel()
        await waiter.value
        XCTAssertGreaterThanOrEqual(socket.closeCalls, 1)
    }

    func testReadyTimeoutWhenNoFrameArrives() async {
        let socket = FakeMuxSocket() // 永不出帧
        do { _ = try await makeConnection(socket).connectAndOpenEvents(readyTimeout: .milliseconds(80)); XCTFail() }
        catch { XCTAssertEqual(error as? MuxError, .readyTimeout) }
    }

    func testWaitUntilClosedReturnsWhenSocketEnds() async throws {
        let socket = FakeMuxSocket()
        socket.enqueue(readyFrame(clientId: "cid-1", streamId: "1"))
        let connection = makeConnection(socket)
        _ = try await connection.connectAndOpenEvents()
        socket.enqueue(nil)
        await connection.waitUntilClosed()
    }

    func testStreamRoutesItemsBothEnvelopesAndErrors() async throws {
        let socket = FakeMuxSocket()
        socket.enqueue(readyFrame(clientId: "cid-1", streamId: "1"))
        let connection = makeConnection(socket)
        _ = try await connection.connectAndOpenEvents()
        let stream = try await connection.openStream(streamId: "2", endpoint: "session/follow", args: .object(["agentId": .string("s1")]))
        socket.enqueue(#"{"type":"item","streamId":"2","value":{"hello":"world"}}"#)
        socket.enqueue(#"{"type":"end","streamId":"2"}"#)
        var frames: [MuxFrame] = []
        for try await frame in stream { frames.append(frame) }
        XCTAssertEqual(frames, [.item(.object(["hello": .string("world")])), .end])

        let failing = try await connection.openStream(streamId: "3", endpoint: "session/follow")
        socket.enqueue(#"{"type":"error","streamId":"3","error":{"code":"gateway/input-invalid","message":"bad"}}"#)
        do { for try await _ in failing {} ; XCTFail() }
        catch { XCTAssertEqual(error as? RpcError, .remote(code: "gateway/input-invalid", message: "bad")) }
    }

    func testCancelStreamSendsCancelFrameAndFinishesStream() async throws {
        let socket = FakeMuxSocket()
        socket.enqueue(readyFrame(clientId: "cid-1", streamId: "1"))
        let connection = makeConnection(socket)
        _ = try await connection.connectAndOpenEvents()
        let stream = try await connection.openStream(streamId: "7", endpoint: "session/follow")
        await connection.cancelStream(streamId: "7")
        var frames: [MuxFrame] = []
        for try await frame in stream { frames.append(frame) }
        XCTAssertEqual(frames, [])
        let lastText = try XCTUnwrap(socket.sentTexts.last)
        let sent = try XCTUnwrap(JSONSerialization.jsonObject(with: Data(lastText.utf8)) as? [String: Any])
        XCTAssertEqual(sent["type"] as? String, "cancel")
        XCTAssertEqual(sent["streamId"] as? String, "7")
    }

    func testEventsEndClosesConnectionAndWakesWaiters() async throws {
        let socket = FakeMuxSocket()
        socket.enqueue(readyFrame(clientId: "cid-1", streamId: "1"))
        let connection = makeConnection(socket)
        _ = try await connection.connectAndOpenEvents()
        socket.enqueue(#"{"type":"end","streamId":"1"}"#)
        await connection.waitUntilClosed()
        do {
            _ = try await connection.openStream(streamId: "9", endpoint: "session/follow")
            XCTFail()
        } catch {
            XCTAssertEqual(error as? MuxError, .socketClosed)
        }
    }

    func testEventsErrorClosesConnectionAndPropagatesReason() async throws {
        let socket = FakeMuxSocket()
        socket.enqueue(readyFrame(clientId: "cid-1", streamId: "1"))
        let connection = makeConnection(socket)
        _ = try await connection.connectAndOpenEvents()
        let pending = try await connection.openStream(streamId: "2", endpoint: "session/follow")
        socket.enqueue(#"{"type":"error","streamId":"1","error":{"code":"gateway/internal","message":"boom"}}"#)
        do {
            for try await _ in pending {}
            XCTFail()
        } catch {
            XCTAssertEqual(error as? RpcError, .remote(code: "gateway/internal", message: "boom"))
        }
        await connection.waitUntilClosed()
        do {
            _ = try await connection.openStream(streamId: "3", endpoint: "session/follow")
            XCTFail()
        } catch {
            XCTAssertEqual(error as? MuxError, .socketClosed)
        }
    }

    func testHandshakeSendHangsPastConnectTimeout() async {
        let socket = FakeMuxSocket()
        socket.setSendHandler { _ in
            try await Task.sleep(for: .seconds(10))
        }
        do {
            _ = try await makeConnection(socket).connectAndOpenEvents(connectTimeout: .milliseconds(80), readyTimeout: .milliseconds(80))
            XCTFail()
        } catch {
            XCTAssertEqual(error as? MuxError, .connectTimeout)
        }
    }
}

private func readyFrame(clientId: String, streamId: String) -> String {
    #"{"type":"item","streamId":"\#(streamId)","value":{"type":"ready","clientId":"\#(clientId)","host":{"home":"/home/u"}}}"#
}
