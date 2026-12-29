import Foundation

public struct AIProviderConfiguration: Equatable, Sendable {
    public var apiToken: String
    public var baseURLString: String
    public var model: String

    public init(apiToken: String, baseURLString: String, model: String) {
        self.apiToken = apiToken
        self.baseURLString = baseURLString
        self.model = model
    }

    public var isUsable: Bool {
        guard let base = normalizedBaseURL, !normalizedModel.isEmpty else { return false }
        return !normalizedAPIToken.isEmpty || Self.isLoopback(base)
    }

    public var normalizedAPIToken: String {
        apiToken.trimmingCharacters(in: .whitespacesAndNewlines)
    }

    public var normalizedBaseURL: URL? {
        Self.baseURL(from: baseURLString)
    }

    /// The same canonical address identifies the credential and the actual recipient.
    public static func baseURL(from value: String) -> URL? {
        let address = value.trimmingCharacters(in: .whitespacesAndNewlines)
        guard var parts = URLComponents(string: address),
              let scheme = parts.scheme?.lowercased(),
              let host = parts.host?.lowercased(), !host.isEmpty,
              parts.user == nil, parts.password == nil, parts.query == nil, parts.fragment == nil,
              parts.port.map({ (1...65535).contains($0) }) ?? true,
              !parts.path.split(separator: "/").contains(where: { $0 == "." || $0 == ".." })
        else { return nil }
        parts.scheme = scheme
        parts.host = host
        if (scheme == "https" && parts.port == 443) || (scheme == "http" && parts.port == 80) {
            parts.port = nil
        }
        while parts.percentEncodedPath.hasSuffix("/") { parts.percentEncodedPath.removeLast() }
        guard let url = parts.url, scheme == "https" || (scheme == "http" && isLoopback(url)) else { return nil }
        return url
    }

    public static func isLoopback(_ url: URL) -> Bool {
        guard let host = url.host?.lowercased() else { return false }
        return ["localhost", "127.0.0.1", "[::1]", "::1"].contains(host)
    }

    public var normalizedModel: String {
        model.trimmingCharacters(in: .whitespacesAndNewlines)
    }
}
