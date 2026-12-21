import Foundation

enum RpcError: Error, Equatable, Sendable {
    case capabilityUnavailable(method: String)
    case unauthenticated
    case forbidden
    case remote(code: String, message: String)
    case transport(String)
    case tlsPinMismatch
    case pairingFailed
    case invalidResponse(String)
}

enum RpcErrorMapper {
    static func error(forStatusCode status: Int, failure: RpcFailure?, method: String) -> RpcError? {
        switch status {
        case 401:
            return .unauthenticated
        case 403:
            return .forbidden
        case 404:
            return .capabilityUnavailable(method: method)
        default:
            if status >= 400 {
                return .transport("HTTP \(status)")
            }
        }

        guard let failure else {
            return nil
        }

        switch failure.code {
        case "gateway/invocation-unavailable", "gateway/definition-unavailable":
            return .capabilityUnavailable(method: method)
        default:
            return .remote(code: failure.code, message: failure.message)
        }
    }
}
