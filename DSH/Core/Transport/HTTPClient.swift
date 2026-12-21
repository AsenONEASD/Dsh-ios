import Foundation

struct HTTPResponse: Sendable, Equatable {
    let statusCode: Int
    let headers: [String: String]
    let body: Data
}

protocol HTTPClient: Sendable {
    func send(_ request: URLRequest, pinFingerprint: String?) async throws -> HTTPResponse
}

final class NoRedirectSessionDelegate: NSObject, URLSessionTaskDelegate, @unchecked Sendable {
    func urlSession(
        _ session: URLSession,
        task: URLSessionTask,
        willPerformHTTPRedirection response: HTTPURLResponse,
        newRequest request: URLRequest,
        completionHandler: @escaping (URLRequest?) -> Void
    ) {
        completionHandler(nil)
    }
}

final class URLSessionHTTPClient: HTTPClient, @unchecked Sendable {
    private let configuration: URLSessionConfiguration

    init(configuration: URLSessionConfiguration = .ephemeral) {
        self.configuration = configuration
    }

    func send(_ request: URLRequest, pinFingerprint: String?) async throws -> HTTPResponse {
        let delegate: URLSessionDelegate
        let pinnedDelegate: PinnedSessionDelegate?
        if let pinFingerprint {
            let pinned = PinnedSessionDelegate(expectedFingerprint: pinFingerprint)
            pinnedDelegate = pinned
            delegate = pinned
        } else {
            pinnedDelegate = nil
            delegate = NoRedirectSessionDelegate()
        }

        let session = URLSession(configuration: configuration, delegate: delegate, delegateQueue: nil)
        defer { session.invalidateAndCancel() }

        do {
            let (data, response) = try await session.data(for: request)
            guard let http = response as? HTTPURLResponse else {
                throw RpcError.invalidResponse("Non-HTTP response")
            }
            var headers: [String: String] = [:]
            for (key, value) in http.allHeaderFields {
                guard let name = key as? String, let value = value as? String else { continue }
                headers[name] = value
            }
            return HTTPResponse(statusCode: http.statusCode, headers: headers, body: data)
        } catch {
            if let pinnedDelegate, pinnedDelegate.rejectedMismatch {
                throw RpcError.tlsPinMismatch
            }
            if let rpcError = error as? RpcError {
                throw rpcError
            }
            throw RpcError.transport(error.localizedDescription)
        }
    }
}
