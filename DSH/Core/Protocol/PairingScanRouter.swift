import Foundation

enum PairingScanResult: Equatable, Sendable {
    case lan(HostLink)
    case relay(RelayPairingPayload)
    case invalid
}

enum PairingScanRouter {
    static func route(_ rawValue: String) -> PairingScanResult {
        let trimmed = rawValue.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmed.isEmpty else { return .invalid }
        if let link = HostLink(urlString: trimmed) {
            return .lan(link)
        }
        if let payload = try? RelayPairingPayload(jsonString: trimmed) {
            return .relay(payload)
        }
        return .invalid
    }
}
