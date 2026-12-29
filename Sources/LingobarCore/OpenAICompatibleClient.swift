import Foundation

public enum OpenAICompatibleError: LocalizedError, Equatable, Sendable {
    case unusableConfiguration
    case invalidResponse
    case server(statusCode: Int, message: String)
    case emptyCompletion

    public var errorDescription: String? {
        switch self {
        case .unusableConfiguration:
            "AI provider configuration is incomplete."
        case .invalidResponse:
            "AI provider returned an invalid response."
        case .server(let statusCode, _):
            "AI provider request failed with HTTP \(statusCode)."
        case .emptyCompletion:
            "AI provider returned an empty completion."
        }
    }
}

/// A redirect must never silently move a learner's text or credentials to a second endpoint.
final class AIRequestDelegate: NSObject, URLSessionTaskDelegate {
    static let shared = AIRequestDelegate()

    func urlSession(
        _ session: URLSession, task: URLSessionTask,
        willPerformHTTPRedirection response: HTTPURLResponse, newRequest request: URLRequest,
        completionHandler: @escaping @Sendable (URLRequest?) -> Void
    ) {
        completionHandler(nil)
    }
}

public struct OpenAICompatibleClient: Sendable {
    static let session: URLSession = {
        let config = URLSessionConfiguration.ephemeral
        config.httpShouldSetCookies = false
        config.urlCredentialStorage = nil
        config.urlCache = nil
        return URLSession(configuration: config)
    }()
    public var configuration: AIProviderConfiguration
    public var urlSession: URLSession

    public init(configuration: AIProviderConfiguration, urlSession: URLSession? = nil) {
        self.configuration = configuration
        self.urlSession = urlSession ?? Self.session
    }

    public func complete(system: String, user: String, maxTokens: Int = 4096) async throws -> String {
        let request = try OpenAICompatibleRequestFactory.request(
            configuration: configuration,
            system: system,
            user: user,
            maxTokens: maxTokens
        )
        return try await send(request)
    }

    public func testConnection() async throws -> String {
        let request = try OpenAICompatibleRequestFactory.connectivityTestRequest(configuration: configuration)
        return try await send(request)
    }

    private func send(_ request: URLRequest) async throws -> String {
        try Task.checkCancellation()
        let (data, response) = try await urlSession.data(for: request, delegate: AIRequestDelegate.shared)
        try Task.checkCancellation()
        guard let http = response as? HTTPURLResponse else {
            throw OpenAICompatibleError.invalidResponse
        }
        guard (200..<300).contains(http.statusCode) else {
            // Some gateways echo request content. Do not copy response bodies into errors or logs.
            throw OpenAICompatibleError.server(statusCode: http.statusCode, message: "")
        }

        let decoded = try JSONDecoder().decode(OpenAIChatResponse.self, from: data)
        guard let content = decoded.choices.first?.message.content,
              !content.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty else {
            throw OpenAICompatibleError.emptyCompletion
        }
        return content
    }
}

public enum OpenAICompatibleRequestFactory {
    public static func request(
        configuration: AIProviderConfiguration,
        system: String,
        user: String,
        maxTokens: Int = 4096
    ) throws -> URLRequest {
        try build(configuration: configuration, system: system, user: user, maxTokens: maxTokens, isTest: false)
    }

    public static func connectivityTestRequest(
        configuration: AIProviderConfiguration
    ) throws -> URLRequest {
        try build(configuration: configuration, system: "Reply with exactly: pong", user: "ping", maxTokens: 8, isTest: true)
    }

    private static func build(
        configuration: AIProviderConfiguration, system: String, user: String, maxTokens: Int, isTest: Bool
    ) throws -> URLRequest {
        guard configuration.isUsable, let baseURL = configuration.normalizedBaseURL else {
            throw OpenAICompatibleError.unusableConfiguration
        }
        let isAnthropic = baseURL.host == "api.anthropic.com"
        var request = URLRequest(url: baseURL.appending(path: "chat/completions"))
        request.httpMethod = "POST"
        request.timeoutInterval = isTest ? 30 : 120
        request.setValue("application/json", forHTTPHeaderField: "Content-Type")
        if !configuration.normalizedAPIToken.isEmpty {
            request.setValue("Bearer \(configuration.normalizedAPIToken)", forHTTPHeaderField: "Authorization")
        }
        let body = OpenAIChatRequest(
            model: configuration.normalizedModel,
            messages: [
                OpenAIMessage(role: "system", content: system),
                OpenAIMessage(role: "user", content: user)
            ],
            temperature: isAnthropic ? nil : 0,
            maxTokens: maxTokens,
            responseFormat: isTest || isAnthropic ? nil : OpenAIResponseFormat(type: "json_object"),
            thinking: thinkingConfiguration(for: configuration),
            stream: false
        )
        request.httpBody = try JSONEncoder().encode(body)
        return request
    }

    private static func thinkingConfiguration(for configuration: AIProviderConfiguration) -> OpenAIThinkingConfig? {
        let model = configuration.normalizedModel.lowercased()
        guard configuration.normalizedBaseURL?.host == "api.deepseek.com",
              model == "deepseek-flash" || model.hasPrefix("deepseek-v4") else {
            return nil
        }
        return OpenAIThinkingConfig(type: "disabled")
    }
}

public struct OpenAIChatRequest: Codable, Equatable, Sendable {
    public var model: String
    public var messages: [OpenAIMessage]
    public var temperature: Double?
    public var maxTokens: Int?
    public var responseFormat: OpenAIResponseFormat?
    public var thinking: OpenAIThinkingConfig?
    public var stream: Bool

    public init(
        model: String,
        messages: [OpenAIMessage],
        temperature: Double?,
        maxTokens: Int? = nil,
        responseFormat: OpenAIResponseFormat? = nil,
        thinking: OpenAIThinkingConfig? = nil,
        stream: Bool
    ) {
        self.model = model
        self.messages = messages
        self.temperature = temperature
        self.maxTokens = maxTokens
        self.responseFormat = responseFormat
        self.thinking = thinking
        self.stream = stream
    }

    enum CodingKeys: String, CodingKey {
        case model
        case messages
        case temperature
        case maxTokens = "max_tokens"
        case responseFormat = "response_format"
        case thinking
        case stream
    }
}

public struct OpenAIResponseFormat: Codable, Equatable, Sendable {
    public var type: String

    public init(type: String) {
        self.type = type
    }
}

public struct OpenAIThinkingConfig: Codable, Equatable, Sendable {
    public var type: String

    public init(type: String) {
        self.type = type
    }
}

public struct OpenAIMessage: Codable, Equatable, Sendable {
    public var role: String
    public var content: String

    public init(role: String, content: String) {
        self.role = role
        self.content = content
    }
}

struct OpenAIChatResponse: Decodable {
    var choices: [Choice]

    struct Choice: Decodable {
        var message: OpenAIMessage
    }
}
