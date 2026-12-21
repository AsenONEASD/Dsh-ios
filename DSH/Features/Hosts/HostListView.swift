import SwiftUI

@MainActor
struct HostListView: View {
    @ObservedObject var model: HostListModel
    @State private var isPresentingPair = false

    var body: some View {
        NavigationView {
            List {
                if model.hosts.isEmpty {
                    Text("还没有主机，点击右上角“添加主机”。")
                        .foregroundStyle(.secondary)
                }
                ForEach(model.hosts) { host in
                    Button {
                        Task {
                            await model.connect(to: host.id)
                        }
                    } label: {
                        HostRow(
                            host: host,
                            reachability: model.reachability[host.id] ?? .unknown,
                            phase: model.activeHostID == host.id ? model.connectionPhase : nil
                        )
                    }
                    .buttonStyle(.plain)
                }
                .onDelete { offsets in
                    let ids = offsets.compactMap { index in
                        model.hosts.indices.contains(index) ? model.hosts[index].id : nil
                    }
                    for id in ids {
                        model.removeHost(id)
                    }
                }
            }
            .navigationTitle("主机")
            .toolbar {
                ToolbarItem(placement: .navigationBarTrailing) {
                    Button("添加主机") {
                        isPresentingPair = true
                    }
                }
            }
            .sheet(isPresented: $isPresentingPair) {
                PairHostView(model: model)
            }
            .refreshable {
                await model.refreshReachability()
            }
        }
        .task {
            model.load()
            await model.refreshReachability()
        }
    }
}

@MainActor
private struct HostRow: View {
    let host: HostProfile
    let reachability: HostReachability
    let phase: ConnectionPhase?

    var body: some View {
        VStack(alignment: .leading, spacing: 6) {
            HStack {
                Text(host.name)
                    .font(.headline)
                    .foregroundStyle(.primary)
                Spacer()
                Text(Self.label(for: reachability))
                    .font(.caption.weight(.semibold))
                    .foregroundStyle(Self.color(for: reachability))
            }
            HStack(spacing: 8) {
                Text(Self.modeLabel(for: host.connection))
                if let lastSeen = host.lastSeenAt {
                    Text("最近在线：\(lastSeen.formatted(date: .abbreviated, time: .shortened))")
                } else {
                    Text("尚未在线")
                }
            }
            .font(.caption)
            .foregroundStyle(.secondary)
            if let phase {
                Text(Self.phaseLabel(for: phase))
                    .font(.caption)
                    .foregroundStyle(.secondary)
            }
        }
        .padding(.vertical, 4)
    }

    private static func label(for reachability: HostReachability) -> String {
        switch reachability {
        case .unknown: return "未知"
        case .checking: return "检测中"
        case .online: return "在线"
        case .offline: return "离线"
        case .noNetwork: return "无网络"
        case .authRequired: return "需要认证"
        case .forbidden: return "禁止访问"
        case .tlsPinMismatch: return "证书不匹配"
        }
    }

    private static func color(for reachability: HostReachability) -> Color {
        switch reachability {
        case .online: return .green
        case .offline: return .red
        case .noNetwork, .unknown, .checking, .forbidden: return .gray
        case .authRequired: return .orange
        case .tlsPinMismatch: return .purple
        }
    }

    private static func modeLabel(for connection: HostProfile.Connection) -> String {
        switch connection {
        case .lan: return "局域网"
        case .relay: return "Relay"
        }
    }

    private static func phaseLabel(for phase: ConnectionPhase) -> String {
        switch phase {
        case .idle: return "空闲"
        case .connecting: return "连接中…"
        case .ready: return "已连接"
        case .reconnecting(let attempt, _): return "重连中（第 \(attempt + 1) 次）"
        case .unauthenticated: return "未认证"
        case .forbidden: return "禁止访问"
        case .tlsPinMismatch: return "证书不匹配"
        case .failed(let message): return "失败：\(message)"
        }
    }
}
