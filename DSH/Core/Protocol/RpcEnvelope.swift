import Foundation

struct RpcRequestEnvelope<Args: Encodable>: Encodable {
    struct Payload: Encodable {
        let args: Args
    }

    let type: String
    let rpcId: String
    let method: String
    let payload: Payload

    init(method: String, args: Args, rpcId: String = UUID().uuidString) {
        self.type = "client-request"
        self.rpcId = rpcId
        self.method = method
        self.payload = Payload(args: args)
    }
}

struct RpcFailure: Decodable, Equatable, Sendable {
    let code: String
    let message: String
}

enum RpcResult<Value: Decodable & Equatable>: Decodable, Equatable {
    case success(Value)
    case failure(RpcFailure)

    private enum CodingKeys: String, CodingKey {
        case ok
        case value
        case error
    }

    init(from decoder: Decoder) throws {
        let container = try decoder.container(keyedBy: CodingKeys.self)
        let ok = try container.decode(Bool.self, forKey: .ok)
        if ok {
            if container.contains(.value), try !container.decodeNil(forKey: .value) {
                self = .success(try container.decode(Value.self, forKey: .value))
            } else {
                self = .success(try JSONDecoder().decode(Value.self, from: Data("{}".utf8)))
            }
        } else {
            self = .failure(try container.decode(RpcFailure.self, forKey: .error))
        }
    }
}

struct RpcResponseEnvelope<Value: Decodable & Equatable>: Decodable, Equatable {
    let type: String
    let rpcId: String
    let result: RpcResult<Value>
}

struct EmptyValue: Decodable, Equatable, Sendable {}
