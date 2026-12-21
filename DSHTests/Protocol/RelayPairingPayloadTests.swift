import XCTest
@testable import DSH

final class RelayPairingPayloadTests: XCTestCase {
    private let valid = #"{"v":1,"kind":"dsh-relay-pair","url":"https://192.168.1.5:3443","plainUrl":"http://192.168.1.5:3444","fingerprint":"FP","code":"48213977","expiresAt":1755500000000}"#

    func testParsesValidPayloadAndOptionalFields() throws {
        let payload = try RelayPairingPayload(jsonString: valid)
        XCTAssertEqual(payload.url.absoluteString, "https://192.168.1.5:3443")
        XCTAssertEqual(payload.fingerprint, "FP")
        XCTAssertEqual(payload.code, "48213977")
        let minimal = try RelayPairingPayload(jsonString: #"{"v":1,"kind":"dsh-relay-pair","url":"https://x","code":"1"}"#)
        XCTAssertNil(minimal.fingerprint)
        XCTAssertNil(minimal.plainUrl)
    }

    func testRejectsUnknownKindAndFutureVersion() {
        XCTAssertThrowsError(try RelayPairingPayload(jsonString: #"{"v":1,"kind":"other","url":"https://x","code":"1"}"#))
        XCTAssertThrowsError(try RelayPairingPayload(jsonString: #"{"v":2,"kind":"dsh-relay-pair","url":"https://x","code":"1"}"#))
        XCTAssertThrowsError(try RelayPairingPayload(jsonString: #"{"v":0,"kind":"dsh-relay-pair","url":"https://x","code":"1"}"#))
        XCTAssertThrowsError(try RelayPairingPayload(jsonString: #"{"v":-1,"kind":"dsh-relay-pair","url":"https://x","code":"1"}"#))
        XCTAssertThrowsError(try RelayPairingPayload(jsonString: "not json"))
    }
}
