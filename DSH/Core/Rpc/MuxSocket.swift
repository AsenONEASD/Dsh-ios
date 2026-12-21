import Foundation

protocol MuxSocket: Sendable {
    func connect(url: URL, headers: [String: String]) async throws
    func send(text: String) async throws
    func receive() async throws -> String?
    func close() async
}

final class URLSessionWebSocketMuxSocket: MuxSocket, @unchecked Sendable {
    private let session: URLSession
    private let lock = NSLock()
    private var task: URLSessionWebSocketTask?

    init(session: URLSession = .shared) {
        self.session = session
    }

    func connect(url: URL, headers: [String: String]) async throws {
        var request = URLRequest(url: url)
        for (name, value) in headers {
            request.setValue(value, forHTTPHeaderField: name)
        }
        let webSocketTask = session.webSocketTask(with: request)
        lock.withLock {
            task = webSocketTask
        }
        webSocketTask.resume()
    }

    func send(text: String) async throws {
        guard lock.withLock({ task }) != nil else {
            throw MuxError.socketClosed
        }
        try await withTaskCancellationHandler {
            guard let webSocketTask = self.lock.withLock({ self.task }) else {
                throw MuxError.socketClosed
            }
            do {
                try await webSocketTask.send(.string(text))
            } catch {
                if Task.isCancelled {
                    throw CancellationError()
                }
                throw error
            }
        } onCancel: {
            self.cancelCurrentTask()
        }
    }

    func receive() async throws -> String? {
        guard lock.withLock({ task }) != nil else {
            return nil
        }
        return try await withTaskCancellationHandler {
            guard let webSocketTask = self.lock.withLock({ self.task }) else {
                return nil
            }
            do {
                let message = try await webSocketTask.receive()
                switch message {
                case .string(let text):
                    return text
                case .data(let data):
                    return String(data: data, encoding: .utf8)
                @unknown default:
                    return nil
                }
            } catch {
                if Task.isCancelled || webSocketTask.closeCode != .invalid {
                    return nil
                }
                throw error
            }
        } onCancel: {
            self.cancelCurrentTask()
        }
    }

    func close() async {
        let webSocketTask = lock.withLock { () -> URLSessionWebSocketTask? in
            let current = task
            task = nil
            return current
        }
        webSocketTask?.cancel(with: .goingAway, reason: nil)
    }

    private func cancelCurrentTask() {
        lock.withLock { task }?.cancel(with: .goingAway, reason: nil)
    }
}
