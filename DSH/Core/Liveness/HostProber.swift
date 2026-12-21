import Foundation
import Network

protocol NetworkStatusProviding: Sendable {
    func isConnected() async -> Bool
}

final class PathStatusTracker: @unchecked Sendable {
    private let lock = NSLock()
    private var connected: Bool?
    private var waiters: [CheckedContinuation<Bool, Never>] = []

    func waitForConnection() async -> Bool {
        await withCheckedContinuation { (continuation: CheckedContinuation<Bool, Never>) in
            let value: Bool? = lock.withLock { () -> Bool? in
                if let current = connected {
                    return current
                }
                waiters.append(continuation)
                return nil
            }
            if let value {
                continuation.resume(returning: value)
            }
        }
    }

    func update(connected value: Bool) {
        let pending: [CheckedContinuation<Bool, Never>] = lock.withLock {
            connected = value
            let current = waiters
            waiters.removeAll()
            return current
        }
        for waiter in pending {
            waiter.resume(returning: value)
        }
    }
}

final class NWPathNetworkStatus: NetworkStatusProviding, @unchecked Sendable {
    private let monitor: NWPathMonitor
    private let queue = DispatchQueue(label: "com.asenoneasd.dsh.network-status")
    private let tracker = PathStatusTracker()

    init() {
        monitor = NWPathMonitor()
        let tracker = self.tracker
        monitor.pathUpdateHandler = { path in
            tracker.update(connected: path.status == .satisfied)
        }
        monitor.start(queue: queue)
    }

    deinit {
        monitor.cancel()
    }

    func isConnected() async -> Bool {
        await tracker.waitForConnection()
    }
}

struct HostProber: Sendable {
    let http: any HTTPClient
    let network: any NetworkStatusProviding

    func probe(_ host: HostProfile, credentials: HostCredentials?) async -> HostReachability {
        guard await network.isConnected() else {
            return .noNetwork
        }
        switch host.connection {
        case .lan(let baseURL):
            return await probeLAN(baseURL: baseURL)
        case .relay(let baseURL, let fingerprint):
            return await probeRelay(baseURL: baseURL, fingerprint: fingerprint)
        }
    }

    private func probeLAN(baseURL: URL) async -> HostReachability {
        var request = URLRequest(url: baseURL)
        request.timeoutInterval = 3
        do {
            let response = try await http.send(request, pinFingerprint: nil)
            switch response.statusCode {
            case 401:
                return .authRequired
            case 403:
                return .forbidden
            case ..<500:
                return .online
            default:
                return .offline
            }
        } catch {
            return .offline
        }
    }

    private func probeRelay(baseURL: URL, fingerprint: String?) async -> HostReachability {
        do {
            _ = try await RelayPairingClient(http: http).resolveHealth(
                baseURL: baseURL,
                pinFingerprint: fingerprint
            )
            return .online
        } catch let error as RpcError {
            switch error {
            case .tlsPinMismatch:
                return .tlsPinMismatch
            case .unauthenticated:
                return .authRequired
            case .forbidden:
                return .forbidden
            default:
                return .offline
            }
        } catch {
            return .offline
        }
    }
}
