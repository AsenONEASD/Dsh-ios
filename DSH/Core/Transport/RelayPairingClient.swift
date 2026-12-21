import Foundation

struct PairingResult: Decodable, Equatable, Sendable {
    let deviceId: String
    let token: String
    let expiresAt: Int64?
    let fingerprint: String?
}

struct RelayPairingClient: Sendable {
    let http: any HTTPClient

    private struct HealthStatus: Decodable {
        let ok: Bool
    }

    private struct PairRequestBody: Encodable {
        let code: String
        let name: String
    }

    func resolveHealth(baseURL: URL, pinFingerprint: String?) async throws -> URL {
        let healthURL = baseURL.appendingPathComponent("relay/health")
        let response = try await http.send(healthRequest(url: healthURL), pinFingerprint: pinFingerprint)

        switch response.statusCode {
        case 300..<400:
            guard let location = headerValue("Location", in: response.headers),
                  let target = URL(string: location, relativeTo: healthURL)?.absoluteURL,
                  target.path.hasSuffix("/relay/health"),
                  let origin = originURL(from: target) else {
                throw RpcError.transport("Unexpected relay health redirect")
            }
            let resolvedHealthURL = origin.appendingPathComponent("relay/health")
            let secondResponse = try await http.send(healthRequest(url: resolvedHealthURL), pinFingerprint: pinFingerprint)
            try validateHealthStatus(secondResponse.statusCode)
            guard secondResponse.statusCode == 200, isValidHealth(secondResponse.body) else {
                throw RpcError.transport("Relay health check failed (HTTP \(secondResponse.statusCode))")
            }
            return origin
        case 200:
            guard isValidHealth(response.body) else {
                throw RpcError.transport("Relay health check failed")
            }
            return normalizedBaseURL(baseURL)
        case 401:
            throw RpcError.unauthenticated
        case 403:
            throw RpcError.forbidden
        default:
            throw RpcError.transport("Relay health check failed (HTTP \(response.statusCode))")
        }
    }

    func pair(
        baseURL: URL,
        code: String,
        deviceName: String,
        pinFingerprint: String? = nil
    ) async throws -> PairingResult {
        var request = URLRequest(url: baseURL.appendingPathComponent("relay/pair"))
        request.httpMethod = "POST"
        request.timeoutInterval = 10
        request.setValue("application/json", forHTTPHeaderField: "Content-Type")
        request.httpBody = try JSONEncoder().encode(PairRequestBody(code: code, name: deviceName))

        let response = try await http.send(request, pinFingerprint: pinFingerprint)
        if response.statusCode == 403 {
            throw RpcError.pairingFailed
        }
        if !(200..<300).contains(response.statusCode) {
            let failure = try? JSONDecoder().decode(RpcFailure.self, from: response.body)
            if let mapped = RpcErrorMapper.error(forStatusCode: response.statusCode, failure: failure, method: "relay/pair") {
                throw mapped
            }
            throw RpcError.transport("HTTP \(response.statusCode)")
        }
        do {
            return try JSONDecoder().decode(PairingResult.self, from: response.body)
        } catch {
            throw RpcError.invalidResponse("Invalid relay pairing response")
        }
    }

    private func healthRequest(url: URL) -> URLRequest {
        var request = URLRequest(url: url)
        request.timeoutInterval = 3
        return request
    }

    private func validateHealthStatus(_ statusCode: Int) throws {
        switch statusCode {
        case 401:
            throw RpcError.unauthenticated
        case 403:
            throw RpcError.forbidden
        default:
            break
        }
    }

    private func headerValue(_ name: String, in headers: [String: String]) -> String? {
        headers.first { $0.key.caseInsensitiveCompare(name) == .orderedSame }?.value
    }

    private func isValidHealth(_ body: Data) -> Bool {
        guard let status = try? JSONDecoder().decode(HealthStatus.self, from: body) else { return false }
        return status.ok
    }

    private func originURL(from url: URL) -> URL? {
        guard var components = URLComponents(url: url, resolvingAgainstBaseURL: false) else { return nil }
        components.path = "/"
        components.query = nil
        components.fragment = nil
        components.user = nil
        components.password = nil
        return components.url
    }

    private func normalizedBaseURL(_ url: URL) -> URL {
        guard var components = URLComponents(url: url, resolvingAgainstBaseURL: false) else { return url }
        if components.path.isEmpty {
            components.path = "/"
        } else if !components.path.hasSuffix("/") {
            components.path += "/"
        }
        return components.url ?? url
    }
}
