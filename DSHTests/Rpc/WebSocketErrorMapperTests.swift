import XCTest
@testable import DSH

final class WebSocketErrorMapperTests: XCTestCase {
    func testMapsURLErrorToTransport() {
        let mapped = WebSocketErrorMapper.map(
            error: URLError(.cannotConnectToHost),
            response: nil,
            pinDelegate: nil
        )
        XCTAssertEqual(mapped as? RpcError, .transport("WebSocket connection failed"))
    }

    func testPreservesCancellation() {
        let urlCancelled = WebSocketErrorMapper.map(
            error: URLError(.cancelled),
            response: nil,
            pinDelegate: nil
        )
        XCTAssertTrue(urlCancelled is URLError)
        let cancelled = WebSocketErrorMapper.map(
            error: CancellationError(),
            response: nil,
            pinDelegate: nil
        )
        XCTAssertTrue(cancelled is CancellationError)
    }

    func testMapsPinMismatchBeforeTransportError() {
        let delegate = PinnedSessionDelegate(expectedFingerprint: "FP")
        delegate.recordMismatch()
        let mapped = WebSocketErrorMapper.map(
            error: URLError(.cancelled),
            response: nil,
            pinDelegate: delegate
        )
        XCTAssertEqual(mapped as? RpcError, .tlsPinMismatch)
    }

    func testMapsUpgradeHTTPStatusToAuthErrors() throws {
        let url = try XCTUnwrap(URL(string: "https://192.168.1.5:3443/api/remote.mux"))
        let unauthorized = try XCTUnwrap(HTTPURLResponse(
            url: url,
            statusCode: 401,
            httpVersion: nil,
            headerFields: nil
        ))
        XCTAssertEqual(
            WebSocketErrorMapper.map(error: URLError(.badServerResponse), response: unauthorized, pinDelegate: nil) as? RpcError,
            .unauthenticated
        )

        let forbidden = try XCTUnwrap(HTTPURLResponse(
            url: url,
            statusCode: 403,
            httpVersion: nil,
            headerFields: nil
        ))
        XCTAssertEqual(
            WebSocketErrorMapper.map(error: URLError(.badServerResponse), response: forbidden, pinDelegate: nil) as? RpcError,
            .forbidden
        )
    }
}
