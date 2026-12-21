import Foundation
import XCTest
@testable import DSH

@MainActor
final class HostListModelTests: XCTestCase {
    private func tempStore() -> HostStore {
        let url = FileManager.default.temporaryDirectory.appendingPathComponent("dsh-model-\(UUID().uuidString).json")
        addTeardownBlock { try? FileManager.default.removeItem(at: url) }
        return HostStore(fileURL: url)
    }
    private struct OnlineNetwork: NetworkStatusProviding { func isConnected() async -> Bool { true } }

    func testAddLanHostParsesPairsStoresCredentialsAndMarksOnline() async throws {
        let http = FakeHTTPClient { request, _ in
            if request.url?.query?.contains("token=") == true {
                return HTTPResponse(statusCode: 302, headers: ["Set-Cookie": "dsh_session=abc; Path=/"], body: Data())
            }
            return HTTPResponse(statusCode: 200, headers: [:], body: Data())
        }
        let store = tempStore(), credentials = InMemoryCredentialStore()
        let model = HostListModel(store: store, credentials: credentials, http: http, prober: HostProber(http: http, network: OnlineNetwork()))
        await model.addLanHost(linkString: "http://192.168.1.5:3080/?token=t1")
        XCTAssertNil(model.pairingError)
        XCTAssertEqual(model.hosts.count, 1)
        let host = try XCTUnwrap(model.hosts.first)
        XCTAssertEqual(host.name, "192.168.1.5")
        XCTAssertEqual(try credentials.load(hostId: host.id)?.cookieHeader, "dsh_session=abc")
        XCTAssertEqual(model.reachability[host.id], .online)
        XCTAssertNotNil(host.lastSeenAt)
        XCTAssertEqual(try store.load(), model.hosts)
    }

    func testInvalidLinkSetsErrorAndDoesNotPersist() async {
        let http = FakeHTTPClient { _, _ in throw RpcError.transport("should not call") }
        let model = HostListModel(store: tempStore(), credentials: InMemoryCredentialStore(), http: http, prober: HostProber(http: http, network: OnlineNetwork()))
        await model.addLanHost(linkString: "not a link")
        XCTAssertNotNil(model.pairingError)
        XCTAssertTrue(model.hosts.isEmpty)
    }

    func testAddRelayHostPairsAndStoresFingerprint() async throws {
        let payload = #"{"v":1,"kind":"dsh-relay-pair","url":"https://192.168.1.5:3443","fingerprint":"FP","code":"48213977"}"#
        let http = FakeHTTPClient { request, _ in
            switch request.url?.path {
            case "/relay/health": return HTTPResponse(statusCode: 200, headers: [:], body: Data(#"{"service":"dsh-relay","ok":true}"#.utf8))
            case "/relay/pair": return HTTPResponse(statusCode: 200, headers: [:], body: Data(#"{"deviceId":"dev1","token":"tok","fingerprint":"FP"}"#.utf8))
            default: throw RpcError.remote(code: "unexpected", message: "\(request.url?.absoluteString ?? "")")
            }
        }
        let store = tempStore(), credentials = InMemoryCredentialStore()
        let model = HostListModel(store: store, credentials: credentials, http: http, prober: HostProber(http: http, network: OnlineNetwork()))
        await model.addRelayHost(payloadString: payload, deviceName: "iPhone")
        let host = try XCTUnwrap(model.hosts.first)
        XCTAssertEqual(host.connection, .relay(baseURL: URL(string: "https://192.168.1.5:3443/")!, fingerprint: "FP"))
        XCTAssertEqual(try credentials.load(hostId: host.id)?.relayToken, "tok")
        XCTAssertEqual(model.reachability[host.id], .online)
        let pairCall = http.calls.last(where: { $0.request.url?.path == "/relay/pair" })
        XCTAssertEqual(pairCall?.pin, "FP")
        XCTAssertEqual(pairCall?.request.timeoutInterval, 10)
        let healthCalls = http.calls.filter { $0.request.url?.path == "/relay/health" }
        XCTAssertEqual(healthCalls.count, 2)
        XCTAssertTrue(healthCalls.allSatisfy { $0.pin == "FP" })
    }

    func testAddRelayHostRejectsResponseFingerprintMismatch() async throws {
        let payload = #"{"v":1,"kind":"dsh-relay-pair","url":"https://192.168.1.5:3443","fingerprint":"FP","code":"48213977"}"#
        let http = FakeHTTPClient { request, _ in
            switch request.url?.path {
            case "/relay/health": return HTTPResponse(statusCode: 200, headers: [:], body: Data(#"{"service":"dsh-relay","ok":true}"#.utf8))
            case "/relay/pair": return HTTPResponse(statusCode: 200, headers: [:], body: Data(#"{"deviceId":"dev1","token":"tok","fingerprint":"OTHER"}"#.utf8))
            default: return HTTPResponse(statusCode: 404, headers: [:], body: Data())
            }
        }
        let store = tempStore(), credentials = InMemoryCredentialStore()
        let model = HostListModel(store: store, credentials: credentials, http: http, prober: HostProber(http: http, network: OnlineNetwork()))
        await model.addRelayHost(payloadString: payload, deviceName: "iPhone")
        XCTAssertEqual(model.pairingError, "证书指纹不匹配")
        XCTAssertTrue(model.hosts.isEmpty)
        XCTAssertEqual(try store.load(), [])
    }

    func testAddRelayHostAdoptsResponseFingerprintWhenPayloadHasNone() async throws {
        let payload = #"{"v":1,"kind":"dsh-relay-pair","url":"https://192.168.1.5:3443","code":"48213977"}"#
        let http = FakeHTTPClient { request, _ in
            switch request.url?.path {
            case "/relay/health": return HTTPResponse(statusCode: 200, headers: [:], body: Data(#"{"service":"dsh-relay","ok":true}"#.utf8))
            case "/relay/pair": return HTTPResponse(statusCode: 200, headers: [:], body: Data(#"{"deviceId":"dev1","token":"tok","fingerprint":"FP"}"#.utf8))
            default: return HTTPResponse(statusCode: 404, headers: [:], body: Data())
            }
        }
        let store = tempStore(), credentials = InMemoryCredentialStore()
        let model = HostListModel(store: store, credentials: credentials, http: http, prober: HostProber(http: http, network: OnlineNetwork()))
        await model.addRelayHost(payloadString: payload, deviceName: "iPhone")
        XCTAssertNil(model.pairingError)
        let host = try XCTUnwrap(model.hosts.first)
        XCTAssertEqual(host.connection, .relay(baseURL: URL(string: "https://192.168.1.5:3443/")!, fingerprint: "FP"))
        XCTAssertEqual(try credentials.load(hostId: host.id)?.fingerprint, "FP")
    }

    func testConnectActivatesSupervisorAndReportsReady() async {
        struct HoldingConnector: HostConnector {
            func run(onReady: @escaping @Sendable (EventsHandshake) async -> Void) async throws {
                await onReady(EventsHandshake(clientId: "c1", hostHome: nil))
                try? await Task.sleep(for: .seconds(60))
            }
        }
        let http = FakeHTTPClient { _, _ in HTTPResponse(statusCode: 200, headers: [:], body: Data()) }
        let credentials = InMemoryCredentialStore()
        let store = tempStore()
        let host = HostProfile(name: "Mac", connection: .lan(baseURL: URL(string: "http://192.168.1.5:3080/")!))
        try! credentials.save(HostCredentials(hostId: host.id, cookieHeader: "c=1", relayToken: nil, deviceId: nil, fingerprint: nil, expiresAt: nil))
        try! store.save([host])
        let model = HostListModel(store: store, credentials: credentials, http: http, prober: HostProber(http: http, network: OnlineNetwork()), connectorFactory: { _, _ in HoldingConnector() })
        model.load()
        await model.connect(to: host.id)
        XCTAssertEqual(model.activeHostID, host.id)
        XCTAssertEqual(model.connectionPhase, .ready(clientId: "c1"))
    }

    func testRapidConnectCallsDoNotHangOrMixGenerations() async throws {
        let http = FakeHTTPClient { _, _ in HTTPResponse(statusCode: 200, headers: [:], body: Data()) }
        let credentials = InMemoryCredentialStore()
        let store = tempStore()
        let host1 = HostProfile(name: "A", connection: .lan(baseURL: URL(string: "http://192.168.1.5:3080/")!))
        let host2 = HostProfile(name: "B", connection: .lan(baseURL: URL(string: "http://192.168.1.6:3080/")!))
        for host in [host1, host2] {
            try credentials.save(HostCredentials(
                hostId: host.id,
                cookieHeader: "c=1",
                relayToken: nil,
                deviceId: nil,
                fingerprint: nil,
                expiresAt: nil
            ))
        }
        try store.save([host1, host2])
        let gate = AsyncGate()
        let model = HostListModel(
            store: store,
            credentials: credentials,
            http: http,
            prober: HostProber(http: http, network: OnlineNetwork()),
            connectorFactory: { host, _ in
                if host.id == host1.id {
                    return ImmediateConnector(clientId: "c1")
                }
                return GatedConnector(clientId: "c2", gate: gate)
            }
        )
        model.load()

        let firstDone = ConnectFlag()
        let secondDone = ConnectFlag()
        Task { @MainActor in
            await model.connect(to: host1.id)
            firstDone.set()
        }
        Task { @MainActor in
            await model.connect(to: host2.id)
            secondDone.set()
        }

        let firstDeadline = Date().addingTimeInterval(2)
        while !firstDone.value && Date() < firstDeadline {
            try await Task.sleep(for: .milliseconds(10))
        }
        XCTAssertTrue(firstDone.value)
        XCTAssertEqual(model.activeHostID, host2.id)
        if case .ready(let leaked) = model.connectionPhase {
            XCTFail("stale connection phase leaked: \(leaked)")
        }

        await gate.open()
        let secondDeadline = Date().addingTimeInterval(2)
        while !secondDone.value && Date() < secondDeadline {
            try await Task.sleep(for: .milliseconds(10))
        }
        XCTAssertTrue(secondDone.value)
        XCTAssertEqual(model.activeHostID, host2.id)
        XCTAssertEqual(model.connectionPhase, .ready(clientId: "c2"))
        model.removeHost(host2.id)
    }
}

private final class ConnectFlag: @unchecked Sendable {
    private let lock = NSLock()
    private var flag = false

    var value: Bool { lock.withLock { flag } }
    func set() { lock.withLock { flag = true } }
}

private actor AsyncGate {
    private var isOpen = false
    private var waiters: [CheckedContinuation<Void, Never>] = []

    func wait() async {
        if isOpen { return }
        await withCheckedContinuation { continuation in
            waiters.append(continuation)
        }
    }

    func open() {
        isOpen = true
        let pending = waiters
        waiters.removeAll()
        for continuation in pending {
            continuation.resume()
        }
    }
}

private struct ImmediateConnector: HostConnector {
    let clientId: String

    func run(onReady: @escaping @Sendable (EventsHandshake) async -> Void) async throws {
        await onReady(EventsHandshake(clientId: clientId, hostHome: nil))
        try? await Task.sleep(for: .seconds(60))
    }
}

private struct GatedConnector: HostConnector {
    let clientId: String
    let gate: AsyncGate

    func run(onReady: @escaping @Sendable (EventsHandshake) async -> Void) async throws {
        await gate.wait()
        await onReady(EventsHandshake(clientId: clientId, hostHome: nil))
        try? await Task.sleep(for: .seconds(60))
    }
}
