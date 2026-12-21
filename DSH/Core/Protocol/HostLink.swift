import Foundation

struct HostLink: Equatable, Sendable {
    let baseURL: URL
    let token: String

    init?(urlString: String) {
        guard let components = URLComponents(string: urlString),
              let scheme = components.scheme?.lowercased(),
              scheme == "http" || scheme == "https",
              components.host != nil,
              let token = Self.token(from: components),
              !token.isEmpty else {
            return nil
        }
        var base = components
        base.query = nil
        base.fragment = nil
        guard let baseURL = base.url else { return nil }
        self.baseURL = baseURL
        self.token = token
    }

    func endpoint(_ relativePath: String) -> URL {
        baseURL.appendingPathComponent(relativePath)
    }

    private static func token(from components: URLComponents) -> String? {
        for item in components.percentEncodedQueryItems ?? [] {
            guard item.name.removingPercentEncoding == "token" else { continue }
            guard let value = item.value?.removingPercentEncoding, !value.isEmpty else { continue }
            return value
        }
        return nil
    }
}
