import XCTest
@testable import DSH

final class PairingScanRouterTests: XCTestCase {
    func testRoutesLanLaunchLink() throws {
        let result = PairingScanRouter.route(" http://192.168.1.5:3080/?token=abc123 ")
        guard case .lan(let link) = result else {
            return XCTFail("Expected LAN result, got \(result)")
        }
        XCTAssertEqual(link.baseURL.absoluteString, "http://192.168.1.5:3080/")
        XCTAssertEqual(link.token, "abc123")
    }

    func testRoutesRelayPairingPayload() throws {
        let json = #"{"v":1,"kind":"dsh-relay-pair","url":"https://192.168.1.5:3443","fingerprint":"FP","code":"48213977"}"#
        let result = PairingScanRouter.route(json)
        guard case .relay(let payload) = result else {
            return XCTFail("Expected relay result, got \(result)")
        }
        XCTAssertEqual(payload.url.absoluteString, "https://192.168.1.5:3443")
        XCTAssertEqual(payload.code, "48213977")
        XCTAssertEqual(payload.fingerprint, "FP")
    }

    func testRejectsUnknownOrInvalidPayloads() {
        XCTAssertEqual(PairingScanRouter.route(""), .invalid)
        XCTAssertEqual(PairingScanRouter.route("just some text"), .invalid)
        XCTAssertEqual(
            PairingScanRouter.route(#"{"v":1,"kind":"other","url":"https://x","code":"1"}"#),
            .invalid
        )
        XCTAssertEqual(
            PairingScanRouter.route(#"{"v":2,"kind":"dsh-relay-pair","url":"https://x","code":"1"}"#),
            .invalid
        )
    }
}
