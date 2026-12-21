import Foundation

enum HostReachability: Equatable, Sendable {
    case unknown
    case checking
    case online
    case offline
    case noNetwork
    case authRequired
    case forbidden
    case tlsPinMismatch
}
