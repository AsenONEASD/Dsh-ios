import Foundation

enum MuxFrame: Equatable, Sendable {
    case item(JSONValue)
    case error(RpcFailure)
    case end
}

enum MuxError: Error, Equatable, Sendable {
    case socketClosed
    case connectTimeout
    case readyTimeout
    case invalidFrame
}

struct EventsHandshake: Equatable, Sendable {
    let clientId: String
    let hostHome: String?
}

actor MuxConnection {
    private let socket: any MuxSocket
    private let baseURL: URL
    private let headers: @Sendable () -> [String: String]

    private var streams: [String: AsyncThrowingStream<MuxFrame, Error>.Continuation] = [:]
    private var receiveTask: Task<Void, Never>?
    private var closed = false
    private var closeWaiters: [CheckedContinuation<Void, Never>] = []

    init(socket: any MuxSocket, baseURL: URL, headers: @escaping @Sendable () -> [String: String]) {
        self.socket = socket
        self.baseURL = baseURL
        self.headers = headers
    }

    func connectAndOpenEvents(
        connectTimeout: Duration = .seconds(3),
        readyTimeout: Duration = .seconds(5)
    ) async throws -> EventsHandshake {
        let socket = self.socket
        let url = baseURL.appendingPathComponent("api/remote.mux")
        let requestHeaders = headers()
        let openText = try encodeOpenFrame(streamId: "1", endpoint: "$events", args: .object([:]))

        do {
            try await withTimeout(connectTimeout, timeoutError: .connectTimeout) {
                try await socket.connect(url: url, headers: requestHeaders)
                try await socket.send(text: openText)
            }

            let firstText = try await withTimeout(readyTimeout, timeoutError: .readyTimeout) {
                try await socket.receive()
            }
            let handshake = try parseHandshake(firstText)

            startReceiveLoop()
            return handshake
        } catch {
            await socket.close()
            handleSocketEnd(error: error)
            throw error
        }
    }

    func openStream(
        streamId: String,
        endpoint: String,
        args: JSONValue = .object([:])
    ) async throws -> AsyncThrowingStream<MuxFrame, Error> {
        if closed {
            throw MuxError.socketClosed
        }

        let openText = try encodeOpenFrame(streamId: streamId, endpoint: endpoint, args: args)
        let socket = self.socket

        var streamContinuation: AsyncThrowingStream<MuxFrame, Error>.Continuation!
        let stream = AsyncThrowingStream<MuxFrame, Error> { continuation in
            streamContinuation = continuation
        }
        streams[streamId] = streamContinuation

        do {
            try await withTimeout(.seconds(3), timeoutError: .connectTimeout) {
                try await socket.send(text: openText)
            }
        } catch {
            streams.removeValue(forKey: streamId)
            streamContinuation.finish(throwing: error)
            throw error
        }

        return stream
    }

    func cancelStream(streamId: String) async {
        if let continuation = streams.removeValue(forKey: streamId) {
            continuation.finish()
        }
        guard !closed, let cancelText = try? encodeCancelFrame(streamId: streamId) else {
            return
        }
        let socket = self.socket
        _ = try? await withTimeout(.seconds(3), timeoutError: .connectTimeout) {
            try await socket.send(text: cancelText)
        }
    }

    func waitUntilClosed() async {
        if closed {
            return
        }
        await withTaskCancellationHandler {
            await waitForClose()
        } onCancel: {
            Task { await self.close() }
        }
    }

    private func waitForClose() async {
        await withCheckedContinuation { (continuation: CheckedContinuation<Void, Never>) in
            if closed {
                continuation.resume()
            } else {
                closeWaiters.append(continuation)
            }
        }
    }

    func close() async {
        let socket = self.socket
        await socket.close()
        handleSocketEnd(error: nil)
    }

    private func startReceiveLoop() {
        let socket = self.socket
        receiveTask?.cancel()
        receiveTask = Task.detached { [self] in
            while !Task.isCancelled {
                do {
                    guard let text = try await socket.receive() else {
                        await handleSocketEnd(error: nil)
                        return
                    }
                    await route(text: text)
                } catch is CancellationError {
                    return
                } catch {
                    await handleSocketEnd(error: error)
                    return
                }
            }
        }
    }

    private func route(text: String) {
        guard let payload = try? decodeFramePayload(text) else {
            return
        }

        if payload.streamId == "1" {
            switch payload.type {
            case "end":
                handleSocketEnd(error: nil)
            case "error":
                let failure = payload.error ?? RpcFailure(code: "unknown", message: "Malformed mux error frame")
                handleSocketEnd(error: RpcError.remote(code: failure.code, message: failure.message))
            default:
                break
            }
            return
        }

        guard let streamId = payload.streamId,
              let continuation = streams[streamId] else {
            return
        }

        switch payload.type {
        case "item":
            if let value = payload.value {
                continuation.yield(.item(value))
            }
        case "end":
            streams.removeValue(forKey: streamId)
            continuation.yield(.end)
            continuation.finish()
        case "error":
            streams.removeValue(forKey: streamId)
            let failure = payload.error ?? RpcFailure(code: "unknown", message: "Malformed mux error frame")
            continuation.finish(throwing: RpcError.remote(code: failure.code, message: failure.message))
        default:
            break
        }
    }

    private func handleSocketEnd(error: Error?) {
        guard !closed else {
            return
        }
        closed = true
        receiveTask?.cancel()
        receiveTask = nil

        let failure: Error = error ?? MuxError.socketClosed as Error
        let pending = streams.values
        streams.removeAll()
        for continuation in pending {
            continuation.finish(throwing: failure)
        }

        let waiters = closeWaiters
        closeWaiters.removeAll()
        for waiter in waiters {
            waiter.resume()
        }

        let socket = self.socket
        Task.detached {
            await socket.close()
        }
    }
}

private struct MuxFramePayload: Decodable {
    let type: String
    let streamId: String?
    let value: JSONValue?
    let error: RpcFailure?
}

private func decodeFramePayload(_ text: String) throws -> MuxFramePayload {
    try JSONDecoder().decode(MuxFramePayload.self, from: Data(text.utf8))
}

private func encodeOpenFrame(streamId: String, endpoint: String, args: JSONValue) throws -> String {
    try encodeJSON(.object([
        "type": .string("open"),
        "streamId": .string(streamId),
        "endpoint": .string(endpoint),
        "payload": .object(["args": args])
    ]))
}

private func encodeCancelFrame(streamId: String) throws -> String {
    try encodeJSON(.object([
        "type": .string("cancel"),
        "streamId": .string(streamId)
    ]))
}

private func encodeJSON(_ value: JSONValue) throws -> String {
    let data = try JSONEncoder().encode(value)
    guard let text = String(data: data, encoding: .utf8) else {
        throw MuxError.invalidFrame
    }
    return text
}

private func parseHandshake(_ text: String?) throws -> EventsHandshake {
    guard let text else {
        throw MuxError.socketClosed
    }
    guard let frame = try? decodeFramePayload(text),
          frame.type == "item",
          frame.streamId == "1",
          let frameValue = frame.value,
          case .object(let value) = frameValue,
          case .string("ready")? = value["type"],
          case .string(let clientId)? = value["clientId"] else {
        throw MuxError.invalidFrame
    }

    var hostHome: String?
    if case .object(let host)? = value["host"],
       case .string(let home)? = host["home"] {
        hostHome = home
    }
    return EventsHandshake(clientId: clientId, hostHome: hostHome)
}

private func withTimeout<T: Sendable>(
    _ duration: Duration,
    timeoutError: MuxError,
    operation: @escaping @Sendable () async throws -> T
) async throws -> T {
    try await withThrowingTaskGroup(of: T.self) { group in
        group.addTask {
            try await operation()
        }
        group.addTask {
            try await Task.sleep(for: duration)
            throw timeoutError
        }
        defer { group.cancelAll() }
        guard let result = try await group.next() else {
            throw timeoutError
        }
        return result
    }
}
