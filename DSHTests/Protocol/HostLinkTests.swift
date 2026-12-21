import XCTest
@testable import DSH

final class HostLinkTests: XCTestCase {
    func testParsesLaunchLinkAndStripsQuery() throws {
        let link = try XCTUnwrap(HostLink(urlString: "http://192.168.1.5:3080/?token=abc123"))
        XCTAssertEqual(link.baseURL.absoluteString, "http://192.168.1.5:3080/")
        XCTAssertEqual(link.token, "abc123")
        XCTAssertNil(HostLink(urlString: "http://192.168.1.5:3080/"))
    }

    func testPreservesProxyRootAndEncodedToken() throws {
        let link = try XCTUnwrap(HostLink(urlString: "https://example.com/dsh/?token=a%2Bb"))
        XCTAssertEqual(link.token, "a+b")
        XCTAssertEqual(link.endpoint("api/remote.mux").absoluteString, "https://example.com/dsh/api/remote.mux")
    }
}
