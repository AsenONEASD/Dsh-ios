import XCTest
@testable import DSH

final class LanPairingClientTests: XCTestCase {
    func testExchangesTokenForCookieWithoutFollowingRedirect() async throws {
        let http = FakeHTTPClient { _, _ in
            HTTPResponse(statusCode: 302, headers: ["Set-Cookie": "dsh_session=abc; Path=/; HttpOnly"], body: Data())
        }
        let cookie = try await LanPairingClient(http: http).exchangeToken(baseURL: URL(string: "http://192.168.1.5:3080/")!, token: "a+b")
        XCTAssertEqual(cookie, "dsh_session=abc")
        let call = try XCTUnwrap(http.calls.first)
        XCTAssertEqual(call.request.url?.absoluteString, "http://192.168.1.5:3080/?token=a%2Bb")
        XCTAssertNil(call.request.value(forHTTPHeaderField: "Origin"))
    }

    func testPreservesProxyRootPathWhenExchangingToken() async throws {
        let http = FakeHTTPClient { _, _ in
            HTTPResponse(statusCode: 200, headers: ["Set-Cookie": "dsh_session=xyz; Path=/dsh"], body: Data())
        }
        let cookie = try await LanPairingClient(http: http).exchangeToken(baseURL: URL(string: "https://example.com/dsh/")!, token: "a+b")
        XCTAssertEqual(cookie, "dsh_session=xyz")
        let call = try XCTUnwrap(http.calls.first)
        XCTAssertEqual(call.request.url?.absoluteString, "https://example.com/dsh/?token=a%2Bb")
    }

    func testMaps401ToUnauthenticated() async {
        let http = FakeHTTPClient { _, _ in HTTPResponse(statusCode: 401, headers: [:], body: Data()) }
        do {
            _ = try await LanPairingClient(http: http).exchangeToken(baseURL: URL(string: "http://h/")!, token: "t")
            XCTFail()
        } catch {
            XCTAssertEqual(error as? RpcError, .unauthenticated)
        }
    }

    func testMaps403ToForbidden() async {
        let http = FakeHTTPClient { _, _ in HTTPResponse(statusCode: 403, headers: [:], body: Data()) }
        do {
            _ = try await LanPairingClient(http: http).exchangeToken(baseURL: URL(string: "http://h/")!, token: "t")
            XCTFail()
        } catch {
            XCTAssertEqual(error as? RpcError, .forbidden)
        }
    }

    func testNoRedirectDelegateBlocksRedirects() {
        let delegate = NoRedirectSessionDelegate()
        let task = URLSession.shared.dataTask(with: URL(string: "https://example.com")!)
        let response = HTTPURLResponse(url: URL(string: "https://example.com")!, statusCode: 302, httpVersion: nil, headerFields: nil)!
        delegate.urlSession(URLSession.shared, task: task, willPerformHTTPRedirection: response, newRequest: URLRequest(url: URL(string: "https://example.com/next")!)) { XCTAssertNil($0) }
    }
}
