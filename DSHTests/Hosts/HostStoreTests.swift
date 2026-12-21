import XCTest
@testable import DSH

final class HostStoreTests: XCTestCase {
    func testLoadMissingFileIsEmptyAndRoundTrips() throws {
        let url = FileManager.default.temporaryDirectory.appendingPathComponent("dsh-hosts-\(UUID().uuidString).json")
        defer { try? FileManager.default.removeItem(at: url) }
        let store = HostStore(fileURL: url)
        XCTAssertEqual(try store.load(), [])
        let hosts = [HostProfile(name: "Mac", connection: .lan(baseURL: URL(string: "http://192.168.1.5:3080/")!))]
        try store.save(hosts)
        XCTAssertEqual(try store.load(), hosts)
    }

    func testRelayConnectionsRoundTrip() throws {
        let url = FileManager.default.temporaryDirectory.appendingPathComponent("dsh-hosts-\(UUID().uuidString).json")
        defer { try? FileManager.default.removeItem(at: url) }
        let store = HostStore(fileURL: url)
        let hosts = [
            HostProfile(name: "RelayPinned", connection: .relay(baseURL: URL(string: "https://192.168.1.5:3443/")!, fingerprint: "FP")),
            HostProfile(
                name: "RelayDefaultCA",
                connection: .relay(baseURL: URL(string: "https://relay.example/")!, fingerprint: nil),
                lastSeenAt: Date(timeIntervalSince1970: 1_700_000_000)
            ),
        ]
        try store.save(hosts)
        XCTAssertEqual(try store.load(), hosts)
    }
}
