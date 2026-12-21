import XCTest
@testable import DSH

final class ConnectionSupervisorTests: XCTestCase {
    private actor ScriptedConnector: HostConnector {
        enum Step: Sendable { case readyThenEnd(String), fail(RpcError), failURLError, failOther }
        private var steps: [Step]
        private(set) var runs = 0
        init(_ steps: [Step]) { self.steps = steps }
        func run(onReady: @escaping @Sendable (EventsHandshake) async -> Void) async throws {
            runs += 1
            let step = steps.isEmpty ? .fail(.transport("script exhausted")) : steps.removeFirst()
            switch step {
            case .readyThenEnd(let cid): await onReady(EventsHandshake(clientId: cid, hostHome: nil))
            case .fail(let error): throw error
            case .failURLError: throw URLError(.cannotConnectToHost)
            case .failOther:
                throw NSError(domain: "test", code: 1, userInfo: [NSLocalizedDescriptionKey: "token=secret"])
            }
        }
    }

    func testBackoffDoublesCapsAndAppliesJitter() {
        let policy = BackoffPolicy(jitter: { 1.0 })
        XCTAssertEqual((0...6).map { policy.delay(attempt: $0) }, [.milliseconds(500), .seconds(1), .seconds(2), .seconds(4), .seconds(8), .seconds(10), .seconds(10)])
        XCTAssertEqual(BackoffPolicy(jitter: { 0.5 }).delay(attempt: 0), .milliseconds(250))
    }

    func testGenerationEndReconnectsThenStopsOnAuthError() async {
        let connector = ScriptedConnector([.readyThenEnd("c1"), .fail(.unauthenticated)])
        let recorder = SleepRecorder()
        let supervisor = ConnectionSupervisor(connector: connector, backoff: BackoffPolicy(jitter: { 1.0 }), sleep: { recorder.record($0) })
        await supervisor.start()
        var phases: [ConnectionPhase] = []
        for await phase in supervisor.phases { phases.append(phase) }
        XCTAssertEqual(phases, [.idle, .connecting, .ready(clientId: "c1"), .reconnecting(attempt: 0, delay: .milliseconds(500)), .connecting, .unauthenticated])
        XCTAssertEqual(recorder.values, [.milliseconds(500)])
        let runs = await connector.runs
        XCTAssertEqual(runs, 2)
    }

    func testURLErrorAndTransportFailuresReconnectWithBackoff() async {
        let connector = ScriptedConnector([
            .failURLError,
            .fail(.transport("offline")),
            .readyThenEnd("c1"),
            .fail(.unauthenticated)
        ])
        let recorder = SleepRecorder()
        let supervisor = ConnectionSupervisor(
            connector: connector,
            backoff: BackoffPolicy(jitter: { 1.0 }),
            sleep: { recorder.record($0) }
        )
        await supervisor.start()
        var phases: [ConnectionPhase] = []
        for await phase in supervisor.phases { phases.append(phase) }
        XCTAssertEqual(phases, [
            .idle,
            .connecting,
            .reconnecting(attempt: 0, delay: .milliseconds(500)),
            .connecting,
            .reconnecting(attempt: 1, delay: .seconds(1)),
            .connecting,
            .ready(clientId: "c1"),
            .reconnecting(attempt: 0, delay: .milliseconds(500)),
            .connecting,
            .unauthenticated
        ])
        XCTAssertEqual(recorder.values, [.milliseconds(500), .seconds(1), .milliseconds(500)])
        let runs = await connector.runs
        XCTAssertEqual(runs, 4)
    }

    func testUnknownErrorFailsWithGenericMessage() async {
        let connector = ScriptedConnector([.failOther])
        let supervisor = ConnectionSupervisor(connector: connector, sleep: { _ in })
        await supervisor.start()
        var phases: [ConnectionPhase] = []
        for await phase in supervisor.phases { phases.append(phase) }
        XCTAssertEqual(phases.last, .failed("连接失败"))
        if case .failed(let message)? = phases.last {
            XCTAssertFalse(message.contains("secret"))
        } else {
            XCTFail()
        }
    }
}

private final class SleepRecorder: @unchecked Sendable {
    private let lock = NSLock()
    private var storage: [Duration] = []
    func record(_ value: Duration) { lock.lock(); storage.append(value); lock.unlock() }
    var values: [Duration] { lock.lock(); defer { lock.unlock() }; return storage }
}
