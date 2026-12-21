import XCTest
@testable import DSH

final class RelayPairingClientTests: XCTestCase {
    func testHealthResolvesRedirectWithoutFollowingAutomatically() async throws {
        let http = FakeHTTPClient { request, _ in
            XCTAssertEqual(request.timeoutInterval, 3)
            if request.url?.host == "harness.local" {
                return HTTPResponse(statusCode: 302, headers: ["Location": "https://192.168.1.5:3443/relay/health"], body: Data())
            }
            return HTTPResponse(statusCode: 200, headers: [:], body: Data(#"{"service":"dsh-relay","ok":true}"#.utf8))
        }
        let resolved = try await RelayPairingClient(http: http).resolveHealth(baseURL: URL(string: "http://harness.local/")!, pinFingerprint: "FP")
        XCTAssertEqual(resolved.absoluteString, "https://192.168.1.5:3443/")
        XCTAssertEqual(http.calls.count, 2)
        XCTAssertEqual(http.calls.first?.pin, "FP")
    }

    func testPairPostsJSONAndParsesResult() async throws {
        let http = FakeHTTPClient { request, _ in
            XCTAssertEqual(request.httpMethod, "POST")
            XCTAssertEqual(request.url?.path, "/relay/pair")
            XCTAssertEqual(request.value(forHTTPHeaderField: "Content-Type"), "application/json")
            let body = try! JSONSerialization.jsonObject(with: request.httpBody ?? Data()) as! [String: Any]
            XCTAssertEqual(body["code"] as? String, "48213977")
            XCTAssertEqual(body["name"] as? String, "iPhone")
            return HTTPResponse(statusCode: 200, headers: [:], body: Data(#"{"deviceId":"dev1","token":"tok","expiresAt":1755500000000,"fingerprint":"FP"}"#.utf8))
        }
        let result = try await RelayPairingClient(http: http).pair(
            baseURL: URL(string: "https://192.168.1.5:3443")!,
            code: "48213977",
            deviceName: "iPhone",
            pinFingerprint: "FP"
        )
        XCTAssertEqual(result, PairingResult(deviceId: "dev1", token: "tok", expiresAt: 1755500000000, fingerprint: "FP"))
        let call = try XCTUnwrap(http.calls.last)
        XCTAssertEqual(call.pin, "FP")
        XCTAssertEqual(call.request.timeoutInterval, 10)
    }

    func testPair403MapsToPairingFailed() async {
        let http = FakeHTTPClient { _, _ in HTTPResponse(statusCode: 403, headers: [:], body: Data(#"{"error":"pairing-failed"}"#.utf8)) }
        do {
            _ = try await RelayPairingClient(http: http).pair(baseURL: URL(string: "https://h")!, code: "x", deviceName: "iPhone")
            XCTFail()
        } catch {
            XCTAssertEqual(error as? RpcError, .pairingFailed)
        }
    }

    func testHealth401And403MapToAuthErrors() async {
        let unauthorized = FakeHTTPClient { _, _ in HTTPResponse(statusCode: 401, headers: [:], body: Data()) }
        do {
            _ = try await RelayPairingClient(http: unauthorized).resolveHealth(baseURL: URL(string: "https://h/")!, pinFingerprint: "FP")
            XCTFail()
        } catch {
            XCTAssertEqual(error as? RpcError, .unauthenticated)
        }

        let forbidden = FakeHTTPClient { _, _ in HTTPResponse(statusCode: 403, headers: [:], body: Data()) }
        do {
            _ = try await RelayPairingClient(http: forbidden).resolveHealth(baseURL: URL(string: "https://h/")!, pinFingerprint: "FP")
            XCTFail()
        } catch {
            XCTAssertEqual(error as? RpcError, .forbidden)
        }
    }
}
