import XCTest
@testable import DSH

final class HostProberTests: XCTestCase {
    private struct FixedNetwork: NetworkStatusProviding { let connected: Bool; func isConnected() async -> Bool { connected } }
    private let lan = HostProfile(name: "Mac", connection: .lan(baseURL: URL(string: "http://192.168.1.5:3080/")!))
    private let relay = HostProfile(name: "Mac", connection: .relay(baseURL: URL(string: "https://192.168.1.5:3443/")!, fingerprint: "FP"))

    func testOfflineDeviceReturnsNoNetworkWithoutHTTP() async {
        let http = FakeHTTPClient { _, _ in XCTFail("should not call HTTP"); return HTTPResponse(statusCode: 500, headers: [:], body: Data()) }
        let result = await HostProber(http: http, network: FixedNetwork(connected: false)).probe(lan, credentials: nil)
        XCTAssertEqual(result, .noNetwork)
    }

    func testLanStatusMapping() async {
        let cases: [(Int?, HostReachability)] = [(200, .online), (401, .authRequired), (403, .forbidden)]
        for (status, expected) in cases {
            let http = FakeHTTPClient { _, _ in HTTPResponse(statusCode: status!, headers: [:], body: Data()) }
            let result = await HostProber(http: http, network: FixedNetwork(connected: true)).probe(lan, credentials: nil)
            XCTAssertEqual(result, expected)
        }
        let failing = FakeHTTPClient { _, _ in throw RpcError.transport("offline") }
        let offline = await HostProber(http: failing, network: FixedNetwork(connected: true)).probe(lan, credentials: nil)
        XCTAssertEqual(offline, .offline)
    }

    func testRelayProbeUsesPinAndHealthBody() async {
        let http = FakeHTTPClient { request, pin in
            XCTAssertEqual(request.url?.absoluteString, "https://192.168.1.5:3443/relay/health")
            XCTAssertEqual(pin, "FP")
            XCTAssertEqual(request.timeoutInterval, 3)
            return HTTPResponse(statusCode: 200, headers: [:], body: Data(#"{"service":"dsh-relay","ok":true}"#.utf8))
        }
        let result = await HostProber(http: http, network: FixedNetwork(connected: true)).probe(relay, credentials: nil)
        XCTAssertEqual(result, .online)
        let mismatched = FakeHTTPClient { _, _ in throw RpcError.tlsPinMismatch }
        let pinError = await HostProber(http: mismatched, network: FixedNetwork(connected: true)).probe(relay, credentials: nil)
        XCTAssertEqual(pinError, .tlsPinMismatch)
    }

    func testRelayProbeWithoutFingerprintUsesDefaultCAAndHealthTimeout() async {
        let relayNoPin = HostProfile(name: "Mac", connection: .relay(baseURL: URL(string: "https://192.168.1.5:3443/")!, fingerprint: nil))
        let http = FakeHTTPClient { request, pin in
            XCTAssertEqual(request.url?.path, "/relay/health")
            XCTAssertNil(pin)
            XCTAssertEqual(request.timeoutInterval, 3)
            return HTTPResponse(statusCode: 200, headers: [:], body: Data(#"{"service":"dsh-relay","ok":true}"#.utf8))
        }
        let result = await HostProber(http: http, network: FixedNetwork(connected: true)).probe(relayNoPin, credentials: nil)
        XCTAssertEqual(result, .online)
    }

    func testRelayProbeMapsHealth401And403() async {
        let unauthorized = FakeHTTPClient { _, _ in HTTPResponse(statusCode: 401, headers: [:], body: Data()) }
        let authRequired = await HostProber(http: unauthorized, network: FixedNetwork(connected: true)).probe(relay, credentials: nil)
        XCTAssertEqual(authRequired, .authRequired)

        let forbidden = FakeHTTPClient { _, _ in HTTPResponse(statusCode: 403, headers: [:], body: Data()) }
        let denied = await HostProber(http: forbidden, network: FixedNetwork(connected: true)).probe(relay, credentials: nil)
        XCTAssertEqual(denied, .forbidden)
    }

    func testPathStatusWaitsForFirstUpdateBeforeReportingConnected() async throws {
        let tracker = PathStatusTracker()
        let waiting = Task { await tracker.waitForConnection() }
        try await Task.sleep(for: .milliseconds(30))
        tracker.update(connected: true)
        let connected = await waiting.value
        XCTAssertTrue(connected)

        let offlineTracker = PathStatusTracker()
        offlineTracker.update(connected: false)
        let offline = await offlineTracker.waitForConnection()
        XCTAssertFalse(offline)
    }
}
