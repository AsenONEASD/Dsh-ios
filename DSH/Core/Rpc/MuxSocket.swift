import Foundation

protocol MuxSocket: Sendable {
    func connect(url: URL, headers: [String: String]) async throws
    func send(text: String) async throws
    func receive() async throws -> String?
    func close() async
}

enum WebSocketErrorMapper {
    static func map(error: Error, response: URLResponse?, pinDelegate: PinnedSessionDelegate?) -> Error {
        if error is CancellationError || error is MuxError {
            return error
        }
        if let pinDelegate, pinDelegate.rejectedMismatch {
            return RpcError.tlsPinMismatch
        }
        if let rpcError = error as? RpcError {
            return rpcError
        }
        if let http = response as? HTTPURLResponse {
            switch http.statusCode {
            case 401:
                return RpcError.unauthenticated
            case 403:
                return RpcError.forbidden
            default:
                break
            }
        }
        if let urlError = error as? URLError, urlError.code == .cancelled {
            return error
        }
        return RpcError.transport("WebSocket connection failed")
    }
}

final class URLSessionWebSocketMuxSocket: MuxSocket, @unchecked Sendable {
    private let session: URLSession
    private let ownsSession: Bool
    private let pinDelegate: PinnedSessionDelegate?
    private let lock = NSLock()
    private var task: URLSessionWebSocketTask?
    private var sessionInvalidated = false

    init(
        session: URLSession = .shared,
        pinDelegate: PinnedSessionDelegate? = nil,
        ownsSession: Bool = false
    ) {
        self.session = session
        self.pinDelegate = pinDelegate
        self.ownsSession = ownsSession
    }

    deinit {
        if ownsSession {
            session.invalidateAndCancel()
        }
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
                if Task.isCancelled || error is CancellationError {
                    throw CancellationError()
                }
                throw WebSocketErrorMapper.map(
                    error: error,
                    response: webSocketTask.response,
                    pinDelegate: self.pinDelegate
                )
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
                if Task.isCancelled || error is CancellationError || webSocketTask.closeCode != .invalid {
                    return nil
                }
                throw WebSocketErrorMapper.map(
                    error: error,
                    response: webSocketTask.response,
                    pinDelegate: self.pinDelegate
                )
            }
        } onCancel: {
            self.cancelCurrentTask()
        }
    }

    func close() async {
        let (webSocketTask, shouldInvalidate) = lock.withLock { () -> (URLSessionWebSocketTask?, Bool) in
            let current = task
            task = nil
            let invalidate = ownsSession && !sessionInvalidated
            sessionInvalidated = true
            return (current, invalidate)
        }
        webSocketTask?.cancel(with: .goingAway, reason: nil)
        if shouldInvalidate {
            session.invalidateAndCancel()
        }
    }

    private func cancelCurrentTask() {
        lock.withLock { task }?.cancel(with: .goingAway, reason: nil)
    }
}
