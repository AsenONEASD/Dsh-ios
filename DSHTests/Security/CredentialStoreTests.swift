import XCTest
@testable import DSH

final class CredentialStoreTests: XCTestCase {
    func testInMemoryStoreRoundTripOverwriteDelete() throws {
        let store = InMemoryCredentialStore()
        let id = UUID()
        let first = HostCredentials(hostId: id, cookieHeader: "dsh_session=abc", relayToken: nil, deviceId: nil, fingerprint: nil, expiresAt: nil)
        try store.save(first)
        XCTAssertEqual(try store.load(hostId: id), first)
        try store.save(HostCredentials(hostId: id, cookieHeader: nil, relayToken: "tok", deviceId: "dev", fingerprint: "FP", expiresAt: 1))
        XCTAssertEqual(try store.load(hostId: id)?.relayToken, "tok")
        try store.delete(hostId: id)
        XCTAssertNil(try store.load(hostId: id))
    }

    func testKeychainStoreRoundTripAndDelete() throws {
        let store = KeychainCredentialStore(service: "com.asenoneasd.dsh.credentials.tests")
        let id = UUID()
        let creds = HostCredentials(hostId: id, cookieHeader: "c=1", relayToken: nil, deviceId: nil, fingerprint: nil, expiresAt: nil)
        try store.save(creds)
        defer { try? store.delete(hostId: id) }
        XCTAssertEqual(try store.load(hostId: id), creds)
        try store.delete(hostId: id)
        XCTAssertNil(try store.load(hostId: id))
    }
}
