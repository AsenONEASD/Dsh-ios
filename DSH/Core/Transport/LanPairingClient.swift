import Foundation

struct LanPairingClient: Sendable {
    let http: any HTTPClient

    func exchangeToken(baseURL: URL, token: String) async throws -> String {
        var request = URLRequest(url: try tokenExchangeURL(baseURL: baseURL, token: token))
        request.httpMethod = "GET"
        let response = try await http.send(request, pinFingerprint: nil)

        switch response.statusCode {
        case 401:
            throw RpcError.unauthenticated
        case 403:
            throw RpcError.forbidden
        case 400...:
            throw RpcError.transport("HTTP \(response.statusCode)")
        default:
            break
        }

        let cookies = response.headers
            .filter { $0.key.caseInsensitiveCompare("Set-Cookie") == .orderedSame }
            .compactMap { cookiePair(from: $0.value) }
        guard !cookies.isEmpty else {
            throw RpcError.invalidResponse("Missing Set-Cookie header")
        }
        return cookies.joined(separator: "; ")
    }

    private func tokenExchangeURL(baseURL: URL, token: String) throws -> URL {
        guard var components = URLComponents(url: baseURL, resolvingAgainstBaseURL: false) else {
            throw RpcError.invalidResponse("Invalid base URL")
        }
        let allowed = CharacterSet(charactersIn: "ABCDEFGHIJKLMNOPQRSTUVWXYZabcdefghijklmnopqrstuvwxyz0123456789-._~")
        guard let encodedToken = token.addingPercentEncoding(withAllowedCharacters: allowed) else {
            throw RpcError.invalidResponse("Invalid token")
        }
        let item = "token=\(encodedToken)"
        if let existing = components.percentEncodedQuery, !existing.isEmpty {
            components.percentEncodedQuery = "\(existing)&\(item)"
        } else {
            components.percentEncodedQuery = item
        }
        components.fragment = nil
        guard let url = components.url else {
            throw RpcError.invalidResponse("Invalid token exchange URL")
        }
        return url
    }

    private func cookiePair(from headerValue: String) -> String? {
        let firstSegment = headerValue.split(separator: ";", maxSplits: 1, omittingEmptySubsequences: false).first
        let pair = (firstSegment.map(String.init) ?? "").trimmingCharacters(in: .whitespacesAndNewlines)
        guard let equals = pair.firstIndex(of: "=") else { return nil }
        let name = pair[..<equals].trimmingCharacters(in: .whitespaces)
        guard !name.isEmpty else { return nil }
        return pair
    }
}
