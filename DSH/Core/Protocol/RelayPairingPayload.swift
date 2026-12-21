import Foundation

struct RelayPairingPayload: Decodable, Equatable, Sendable {
    enum ValidationError: Error, Equatable {
        case unsupportedKind(String)
        case unsupportedVersion(Int)
    }

    let v: Int
    let kind: String
    let url: URL
    let plainUrl: URL?
    let fingerprint: String?
    let code: String

    init(jsonString: String) throws {
        let payload = try JSONDecoder().decode(RelayPairingPayload.self, from: Data(jsonString.utf8))
        guard payload.kind == "dsh-relay-pair" else {
            throw ValidationError.unsupportedKind(payload.kind)
        }
        guard payload.v <= 1 else {
            throw ValidationError.unsupportedVersion(payload.v)
        }
        self = payload
    }
}
