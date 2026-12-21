import Combine
import Foundation

@MainActor
final class HostListModel: ObservableObject {
    @Published private(set) var hosts: [HostProfile] = []
    @Published private(set) var reachability: [UUID: HostReachability] = [:]
    @Published var pairingError: String?
    @Published private(set) var activeHostID: UUID?
    @Published private(set) var connectionPhase: ConnectionPhase = .idle

    private let store: HostStore
    private let credentials: any CredentialStoring
    private let http: any HTTPClient
    private let prober: HostProber
    private let connectorFactory: @Sendable (HostProfile, HostCredentials) -> any HostConnector

    private var supervisor: ConnectionSupervisor?
    private var phaseTask: Task<Void, Never>?
    private var generation = 0
    private var settledGeneration: Int?
    private var firstSettled: CheckedContinuation<Void, Never>?

    init(
        store: HostStore,
        credentials: any CredentialStoring,
        http: any HTTPClient,
        prober: HostProber,
        connectorFactory: @escaping @Sendable (HostProfile, HostCredentials) -> any HostConnector = HostListModel.liveConnector
    ) {
        self.store = store
        self.credentials = credentials
        self.http = http
        self.prober = prober
        self.connectorFactory = connectorFactory
    }

    func load() {
        do {
            hosts = try store.load()
        } catch {
            hosts = []
        }
    }

    func refreshReachability() async {
        let snapshot = hosts
        guard !snapshot.isEmpty else { return }
        for host in snapshot {
            reachability[host.id] = .checking
        }
        let prober = self.prober
        let credentials = self.credentials
        let results: [(UUID, HostReachability)] = await withTaskGroup(of: (UUID, HostReachability).self) { group in
            for host in snapshot {
                group.addTask {
                    let stored = try? credentials.load(hostId: host.id)
                    let result = await prober.probe(host, credentials: stored)
                    return (host.id, result)
                }
            }
            var collected: [(UUID, HostReachability)] = []
            for await result in group {
                collected.append(result)
            }
            return collected
        }
        for (id, result) in results {
            applyProbeResult(id: id, result: result)
        }
    }

    func addLanHost(linkString: String, name: String? = nil) async {
        pairingError = nil
        guard let link = HostLink(urlString: linkString.trimmingCharacters(in: .whitespacesAndNewlines)) else {
            pairingError = "链接无效"
            return
        }
        do {
            let cookieHeader = try await LanPairingClient(http: http)
                .exchangeToken(baseURL: link.baseURL, token: link.token)
            let host = HostProfile(
                name: name ?? link.baseURL.host ?? "DSH",
                connection: .lan(baseURL: link.baseURL)
            )
            try credentials.save(HostCredentials(
                hostId: host.id,
                cookieHeader: cookieHeader,
                relayToken: nil,
                deviceId: nil,
                fingerprint: nil,
                expiresAt: nil
            ))
            hosts.append(host)
            try store.save(hosts)
            await probeAndUpdate(host)
        } catch {
            pairingError = Self.message(for: error)
        }
    }

    func addRelayHost(payloadString: String, deviceName: String) async {
        pairingError = nil
        let payload: RelayPairingPayload
        do {
            payload = try RelayPairingPayload(
                jsonString: payloadString.trimmingCharacters(in: .whitespacesAndNewlines)
            )
        } catch {
            pairingError = "配对码无效"
            return
        }
        do {
            let client = RelayPairingClient(http: http)
            let baseURL = try await client.resolveHealth(
                baseURL: payload.url,
                pinFingerprint: payload.fingerprint
            )
            let result = try await client.pair(
                baseURL: baseURL,
                code: payload.code,
                deviceName: deviceName,
                pinFingerprint: payload.fingerprint
            )
            let fingerprint: String?
            if let expected = payload.fingerprint {
                if let returned = result.fingerprint, returned != expected {
                    throw RpcError.tlsPinMismatch
                }
                fingerprint = expected
            } else {
                fingerprint = result.fingerprint
            }
            let host = HostProfile(
                name: baseURL.host ?? "DSH",
                connection: .relay(baseURL: baseURL, fingerprint: fingerprint)
            )
            try credentials.save(HostCredentials(
                hostId: host.id,
                cookieHeader: nil,
                relayToken: result.token,
                deviceId: result.deviceId,
                fingerprint: fingerprint,
                expiresAt: result.expiresAt
            ))
            hosts.append(host)
            try store.save(hosts)
            await probeAndUpdate(host)
        } catch {
            pairingError = Self.message(for: error)
        }
    }

    func connect(to hostID: UUID) async {
        guard let host = hosts.first(where: { $0.id == hostID }) else { return }
        stopActiveConnection()
        let currentGeneration = generation
        activeHostID = host.id
        do {
            guard let stored = try credentials.load(hostId: hostID),
                  Self.hasUsableCredentials(host: host, credentials: stored) else {
                connectionPhase = .unauthenticated
                return
            }
            connectionPhase = .connecting
            let supervisor = ConnectionSupervisor(connector: connectorFactory(host, stored))
            self.supervisor = supervisor
            let stream = supervisor.phases
            await supervisor.start()
            guard currentGeneration == generation else {
                await supervisor.stop()
                return
            }
            await withCheckedContinuation { (continuation: CheckedContinuation<Void, Never>) in
                guard currentGeneration == generation else {
                    continuation.resume()
                    return
                }
                firstSettled = continuation
                settledGeneration = currentGeneration
                phaseTask = Task { @MainActor [weak self] in
                    for await phase in stream {
                        guard let self else { break }
                        self.apply(phase: phase, generation: currentGeneration)
                    }
                    self?.finish(generation: currentGeneration)
                }
            }
        } catch {
            guard currentGeneration == generation else { return }
            connectionPhase = .failed("凭据读取失败")
        }
    }

    func removeHost(_ id: UUID) {
        if activeHostID == id {
            stopActiveConnection()
            activeHostID = nil
            connectionPhase = .idle
        }
        try? credentials.delete(hostId: id)
        hosts.removeAll { $0.id == id }
        reachability[id] = nil
        try? store.save(hosts)
    }

    nonisolated static func liveConnector(_ host: HostProfile, _ credentials: HostCredentials) -> any HostConnector {
        switch host.connection {
        case .lan(let baseURL):
            let cookieHeader = credentials.cookieHeader ?? ""
            return LanConnector(baseURL: baseURL, cookieHeader: cookieHeader, socket: {
                URLSessionWebSocketMuxSocket()
            })
        case .relay(let baseURL, let fingerprint):
            let token = credentials.relayToken ?? ""
            if let fingerprint {
                return RelayConnector(baseURL: baseURL, token: token, socket: {
                    let delegate = PinnedSessionDelegate(expectedFingerprint: fingerprint)
                    let session = URLSession(configuration: .ephemeral, delegate: delegate, delegateQueue: nil)
                    return URLSessionWebSocketMuxSocket(
                        session: session,
                        pinDelegate: delegate,
                        ownsSession: true
                    )
                })
            }
            return RelayConnector(baseURL: baseURL, token: token, socket: {
                URLSessionWebSocketMuxSocket()
            })
        }
    }

    static func live() -> HostListModel {
        let http = URLSessionHTTPClient()
        return HostListModel(
            store: HostStore(),
            credentials: KeychainCredentialStore(),
            http: http,
            prober: HostProber(http: http, network: NWPathNetworkStatus())
        )
    }

    private func probeAndUpdate(_ host: HostProfile) async {
        let stored = try? credentials.load(hostId: host.id)
        let result = await prober.probe(host, credentials: stored)
        applyProbeResult(id: host.id, result: result)
    }

    private func applyProbeResult(id: UUID, result: HostReachability) {
        guard hosts.contains(where: { $0.id == id }) else { return }
        reachability[id] = result
        guard result == .online, let index = hosts.firstIndex(where: { $0.id == id }) else { return }
        hosts[index].lastSeenAt = Date()
        try? store.save(hosts)
    }

    private func stopActiveConnection() {
        generation += 1
        phaseTask?.cancel()
        phaseTask = nil
        if let supervisor {
            Task { await supervisor.stop() }
        }
        supervisor = nil
        if let waiter = firstSettled {
            firstSettled = nil
            settledGeneration = nil
            waiter.resume()
        }
    }

    private func apply(phase: ConnectionPhase, generation: Int) {
        guard generation == self.generation else { return }
        connectionPhase = phase
        guard settledGeneration == generation, Self.isSettled(phase) else { return }
        settledGeneration = nil
        firstSettled?.resume()
        firstSettled = nil
    }

    private func finish(generation: Int) {
        guard generation == self.generation, settledGeneration == generation else { return }
        settledGeneration = nil
        firstSettled?.resume()
        firstSettled = nil
    }

    private static func isSettled(_ phase: ConnectionPhase) -> Bool {
        switch phase {
        case .ready, .unauthenticated, .forbidden, .tlsPinMismatch, .failed:
            return true
        case .idle, .connecting, .reconnecting:
            return false
        }
    }

    private static func hasUsableCredentials(host: HostProfile, credentials: HostCredentials) -> Bool {
        switch host.connection {
        case .lan:
            return credentials.cookieHeader?.isEmpty == false
        case .relay:
            return credentials.relayToken?.isEmpty == false
        }
    }

    private static func message(for error: Error) -> String {
        guard let rpcError = error as? RpcError else {
            return "配对失败"
        }
        switch rpcError {
        case .unauthenticated:
            return "认证失败，请重新获取配对信息"
        case .forbidden:
            return "主机拒绝了请求"
        case .tlsPinMismatch:
            return "证书指纹不匹配"
        case .pairingFailed:
            return "配对码无效或已过期"
        case .capabilityUnavailable:
            return "主机不支持该操作"
        case .remote:
            return "主机返回错误"
        case .transport, .invalidResponse:
            return "无法连接到主机"
        }
    }
}
