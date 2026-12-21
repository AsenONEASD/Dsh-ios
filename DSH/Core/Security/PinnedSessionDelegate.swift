import Foundation
import Security

final class PinnedSessionDelegate: NSObject, URLSessionDelegate, URLSessionTaskDelegate, @unchecked Sendable {
    let expectedFingerprint: String
    private let lock = NSLock()
    private var mismatch = false

    var rejectedMismatch: Bool {
        lock.lock()
        defer { lock.unlock() }
        return mismatch
    }

    init(expectedFingerprint: String) {
        self.expectedFingerprint = expectedFingerprint
        super.init()
    }

    func recordMismatch() {
        lock.lock()
        mismatch = true
        lock.unlock()
    }

    func urlSession(
        _ session: URLSession,
        didReceive challenge: URLAuthenticationChallenge,
        completionHandler: @escaping (URLSession.AuthChallengeDisposition, URLCredential?) -> Void
    ) {
        handle(challenge: challenge, completionHandler: completionHandler)
    }

    func urlSession(
        _ session: URLSession,
        task: URLSessionTask,
        didReceive challenge: URLAuthenticationChallenge,
        completionHandler: @escaping (URLSession.AuthChallengeDisposition, URLCredential?) -> Void
    ) {
        handle(challenge: challenge, completionHandler: completionHandler)
    }

    func urlSession(
        _ session: URLSession,
        task: URLSessionTask,
        willPerformHTTPRedirection response: HTTPURLResponse,
        newRequest request: URLRequest,
        completionHandler: @escaping (URLRequest?) -> Void
    ) {
        completionHandler(nil)
    }

    private func handle(
        challenge: URLAuthenticationChallenge,
        completionHandler: @escaping (URLSession.AuthChallengeDisposition, URLCredential?) -> Void
    ) {
        guard challenge.protectionSpace.authenticationMethod == NSURLAuthenticationMethodServerTrust,
              let trust = challenge.protectionSpace.serverTrust else {
            completionHandler(.performDefaultHandling, nil)
            return
        }

        let leafCertificateDER = Self.leafCertificateDER(from: trust)
        switch PinningPolicy.decision(expectedFingerprint: expectedFingerprint, leafCertificateDER: leafCertificateDER) {
        case .acceptPinned:
            completionHandler(.useCredential, URLCredential(trust: trust))
        case .rejectMismatch:
            recordMismatch()
            completionHandler(.cancelAuthenticationChallenge, nil)
        case .useDefault:
            completionHandler(.performDefaultHandling, nil)
        }
    }

    private static func leafCertificateDER(from trust: SecTrust) -> Data? {
        if let chain = SecTrustCopyCertificateChain(trust) as? [SecCertificate],
           let leaf = chain.first {
            return SecCertificateCopyData(leaf) as Data
        }
        if SecTrustGetCertificateCount(trust) > 0,
           let leaf = SecTrustGetCertificateAtIndex(trust, 0) {
            return SecCertificateCopyData(leaf) as Data
        }
        return nil
    }
}
