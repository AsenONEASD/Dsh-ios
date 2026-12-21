import XCTest
@testable import DSH

final class SpkiPinnerTests: XCTestCase {
    func testKnownSHA256Vector() {
        XCTAssertEqual(SpkiPinner.fingerprint(ofSPKIDER: Data("abc".utf8)), "ungWv48Bz+pBQUDeXa4iI7ADYaOWF3qctBD/YfIAFa0=")
    }

    func testExtractsSPKIAndFingerprintFromCertificate() throws {
        XCTAssertEqual(try SpkiPinner.spkiDER(fromCertificateDER: TestCertificate.certDER), TestCertificate.spkiDER)
        XCTAssertEqual(try SpkiPinner.fingerprint(ofCertificateDER: TestCertificate.certDER), TestCertificate.fingerprint)
    }

    func testPinningPolicyDecisions() {
        XCTAssertEqual(PinningPolicy.decision(expectedFingerprint: nil, leafCertificateDER: TestCertificate.certDER), .useDefault)
        XCTAssertEqual(PinningPolicy.decision(expectedFingerprint: TestCertificate.fingerprint, leafCertificateDER: TestCertificate.certDER), .acceptPinned)
        XCTAssertEqual(PinningPolicy.decision(expectedFingerprint: "other", leafCertificateDER: TestCertificate.certDER), .rejectMismatch)
        XCTAssertEqual(PinningPolicy.decision(expectedFingerprint: "other", leafCertificateDER: nil), .rejectMismatch)
    }
}
