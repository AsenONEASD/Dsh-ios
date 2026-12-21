import Foundation

enum ConnectionPhase: Equatable, Sendable {
    case idle
    case connecting
    case ready(clientId: String)
    case reconnecting(attempt: Int, delay: Duration)
    case unauthenticated
    case forbidden
    case tlsPinMismatch
    case failed(String)
}

actor ConnectionSupervisor {
    private let connector: any HostConnector
    private let backoff: BackoffPolicy
    private let sleep: @Sendable (Duration) async -> Void
    private let continuation: AsyncStream<ConnectionPhase>.Continuation
    nonisolated let phases: AsyncStream<ConnectionPhase>

    private var attempt = 0
    private var loopTask: Task<Void, Never>?
    private var stopped = false

    init(
        connector: any HostConnector,
        backoff: BackoffPolicy = .init(),
        sleep: @escaping @Sendable (Duration) async -> Void = { try? await Task.sleep(for: $0) }
    ) {
        self.connector = connector
        self.backoff = backoff
        self.sleep = sleep
        let (stream, continuation) = AsyncStream<ConnectionPhase>.makeStream()
        self.phases = stream
        self.continuation = continuation
    }

    func start() {
        guard loopTask == nil, !stopped else { return }
        emit(.idle)
        loopTask = Task { await self.runLoop() }
    }

    func stop() {
        stopped = true
        loopTask?.cancel()
        loopTask = nil
        continuation.finish()
    }

    private func runLoop() async {
        attempt = 0
        while !stopped && !Task.isCancelled {
            emit(.connecting)
            do {
                try await connector.run { [weak self] handshake in
                    await self?.markReady(handshake)
                }
            } catch {
                if stopped || Task.isCancelled { return }
                if let terminal = Self.terminalPhase(for: error) {
                    emit(terminal)
                    continuation.finish()
                    return
                }
            }
            if stopped || Task.isCancelled { return }
            let delay = backoff.delay(attempt: attempt)
            emit(.reconnecting(attempt: attempt, delay: delay))
            await sleep(delay)
            if stopped || Task.isCancelled { return }
            attempt += 1
        }
    }

    private func markReady(_ handshake: EventsHandshake) {
        attempt = 0
        emit(.ready(clientId: handshake.clientId))
    }

    private func emit(_ phase: ConnectionPhase) {
        guard !stopped else { return }
        continuation.yield(phase)
    }

    private static func terminalPhase(for error: Error) -> ConnectionPhase? {
        if error is MuxError {
            return nil
        }
        guard let rpcError = error as? RpcError else {
            return .failed(String(describing: error))
        }
        switch rpcError {
        case .transport, .invalidResponse:
            return nil
        case .unauthenticated:
            return .unauthenticated
        case .forbidden:
            return .forbidden
        case .tlsPinMismatch:
            return .tlsPinMismatch
        case .capabilityUnavailable(let method):
            return .failed("capabilityUnavailable(\(method))")
        case .remote(let code, let message):
            return .failed("\(code): \(message)")
        case .pairingFailed:
            return .failed("pairingFailed")
        }
    }
}
