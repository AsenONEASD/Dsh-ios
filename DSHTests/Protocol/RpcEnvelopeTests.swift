import XCTest
@testable import DSH

final class RpcEnvelopeTests: XCTestCase {
    private struct Args: Encodable { let name: String }

    func testRequestEnvelopeMatchesGatewayShape() throws {
        let envelope = RpcRequestEnvelope(method: "pluginManager/installBundle", args: Args(name: "dsh-foo"), rpcId: "RID-1")
        let json = try XCTUnwrap(JSONSerialization.jsonObject(with: JSONEncoder().encode(envelope)) as? [String: Any])
        XCTAssertEqual(json["type"] as? String, "client-request")
        XCTAssertEqual(json["rpcId"] as? String, "RID-1")
        XCTAssertEqual(json["method"] as? String, "pluginManager/installBundle")
        let args = try XCTUnwrap((json["payload"] as? [String: Any])?["args"] as? [String: Any])
        XCTAssertEqual(args["name"] as? String, "dsh-foo")
    }

    func testDecodesSuccessAndFailureResponses() throws {
        struct Value: Decodable, Equatable { let greeting: String }
        let ok = Data(#"{"type":"server-response","rpcId":"RID-1","result":{"ok":true,"value":{"greeting":"hi"}}}"#.utf8)
        XCTAssertEqual(try JSONDecoder().decode(RpcResponseEnvelope<Value>.self, from: ok).result, .success(Value(greeting: "hi")))
        let bad = Data(#"{"type":"server-response","rpcId":"RID-2","result":{"ok":false,"error":{"code":"session/agent-busy","message":"busy","details":{}}}}"#.utf8)
        XCTAssertEqual(try JSONDecoder().decode(RpcResponseEnvelope<EmptyValue>.self, from: bad).result,
                       .failure(RpcFailure(code: "session/agent-busy", message: "busy")))
    }

    func testMapsStatusCodesAndGatewayErrors() {
        XCTAssertEqual(RpcErrorMapper.error(forStatusCode: 401, failure: nil, method: "session/list"), .unauthenticated)
        XCTAssertEqual(RpcErrorMapper.error(forStatusCode: 403, failure: nil, method: "session/list"), .forbidden)
        XCTAssertEqual(RpcErrorMapper.error(forStatusCode: 404, failure: nil, method: "models/catalog"), .capabilityUnavailable(method: "models/catalog"))
        XCTAssertEqual(RpcErrorMapper.error(forStatusCode: 200, failure: RpcFailure(code: "gateway/invocation-unavailable", message: "missing"), method: "models/catalog"), .capabilityUnavailable(method: "models/catalog"))
        XCTAssertEqual(RpcErrorMapper.error(forStatusCode: 200, failure: RpcFailure(code: "session/agent-busy", message: "busy"), method: "session/prompt"), .remote(code: "session/agent-busy", message: "busy"))
        XCTAssertNil(RpcErrorMapper.error(forStatusCode: 200, failure: nil, method: "session/list"))
    }
}
