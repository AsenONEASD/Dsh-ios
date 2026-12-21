import Foundation
@testable import DSH

final class FakeMuxSocket: MuxSocket, @unchecked Sendable {
    struct ConnectCall: Equatable, Sendable {
        let url: URL
        let headers: [String: String]
    }

    private let lock = NSLock()
    private var recordedConnectCalls: [ConnectCall] = []
    private var recordedSentTexts: [String] = []
    private var sendHandler: (@Sendable (String) async throws -> Void)?
    private var queue: [String?] = []
    private var waiters: [UUID: CheckedContinuation<String?, Error>] = [:]
    private var waiterOrder: [UUID] = []
    private var closed = false
    private var closeCallCount = 0

    var connectCalls: [ConnectCall] {
        lock.withLock { recordedConnectCalls }
    }

    var closeCalls: Int {
        lock.withLock { closeCallCount }
    }

    var connectedURL: URL? {
        lock.withLock { recordedConnectCalls.last?.url }
    }

    var connectedHeaders: [String: String]? {
        lock.withLock { recordedConnectCalls.last?.headers }
    }

    var sentTexts: [String] {
        lock.withLock { recordedSentTexts }
    }

    func connect(url: URL, headers: [String: String]) async throws {
        lock.withLock {
            recordedConnectCalls.append(ConnectCall(url: url, headers: headers))
        }
    }

    func setSendHandler(_ handler: @escaping @Sendable (String) async throws -> Void) {
        lock.withLock { sendHandler = handler }
    }

    func send(text: String) async throws {
        let handler: (@Sendable (String) async throws -> Void)? = lock.withLock {
            recordedSentTexts.append(text)
            return sendHandler
        }
        if let handler {
            try await handler(text)
        }
    }

    func enqueue(_ text: String?) {
        var resumed: CheckedContinuation<String?, Error>?
        lock.lock()
        if let id = waiterOrder.first, let continuation = waiters.removeValue(forKey: id) {
            waiterOrder.removeFirst()
            resumed = continuation
        } else {
            queue.append(text)
        }
        lock.unlock()
        resumed?.resume(returning: text)
    }

    func receive() async throws -> String? {
        let id = UUID()
        return try await withTaskCancellationHandler {
            try await withCheckedThrowingContinuation { (continuation: CheckedContinuation<String?, Error>) in
                lock.lock()
                if Task.isCancelled {
                    lock.unlock()
                    continuation.resume(throwing: CancellationError())
                    return
                }
                if closed {
                    lock.unlock()
                    continuation.resume(returning: nil)
                    return
                }
                if !queue.isEmpty {
                    let next = queue.removeFirst()
                    lock.unlock()
                    continuation.resume(returning: next)
                    return
                }
                waiters[id] = continuation
                waiterOrder.append(id)
                lock.unlock()
            }
        } onCancel: {
            let continuation: CheckedContinuation<String?, Error>?
            lock.lock()
            continuation = waiters.removeValue(forKey: id)
            if let index = waiterOrder.firstIndex(of: id) {
                waiterOrder.remove(at: index)
            }
            lock.unlock()
            continuation?.resume(throwing: CancellationError())
        }
    }

    func close() async {
        let continuations: [CheckedContinuation<String?, Error>] = lock.withLock {
            closed = true
            closeCallCount += 1
            let pending = waiterOrder.compactMap { waiters.removeValue(forKey: $0) }
            waiterOrder.removeAll()
            return pending
        }
        for continuation in continuations {
            continuation.resume(returning: nil)
        }
    }
}
