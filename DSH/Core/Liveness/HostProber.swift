import Foundation
import Network

protocol NetworkStatusProviding: Sendable {
    func isConnected() async -> Bool
}

final class NWPathNetworkStatus: NetworkStatusProviding, @unchecked Sendable {
    private let monitor: NWPathMonitor
    private let queue = DispatchQueue(label: "com.asenoneasd.dsh.network-status")
    private let lock = NSLock()
    private var connected = false

    init() {
        monitor = NWPathMonitor()
        monitor.pathUpdateHandler = { [weak self] path in
            self?.setConnected(path.status == .satisfied)
        }
        monitor.start(queue: queue)
    }

    deinit {
        monitor.cancel()
    }

    func isConnected() async -> Bool {
        lock.withLock { connected }
    }

    private func setConnected(_ value: Bool) {
        lock.withLock { connected = value }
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
