import Foundation
@testable import DSH

final class FakeHTTPClient: HTTPClient, @unchecked Sendable {
    struct Call {
        let request: URLRequest
        let pin: String?
    }

    private let handler: @Sendable (URLRequest, String?) async throws -> HTTPResponse
    private let lock = NSLock()
    private var recordedCalls: [Call] = []

    var calls: [Call] {
        lock.lock()
        defer { lock.unlock() }
        return recordedCalls
    }

    init(handler: @escaping @Sendable (URLRequest, String?) async throws -> HTTPResponse) {
        self.handler = handler
    }

    func send(_ request: URLRequest, pinFingerprint: String?) async throws -> HTTPResponse {
        lock.lock()
        recordedCalls.append(Call(request: request, pin: pinFingerprint))
        lock.unlock()
        return try await handler(request, pinFingerprint)
    }
}
