import Foundation
import LingobarCore

enum LearningSharedPreview {
    static let examples = [
        "Maya set aside twenty minutes to read.",
        "We set aside some money for repairs.",
        "set aside",
        "steep"
    ]

    static func client(configuration: AIProviderConfiguration) -> OpenAICompatibleClient {
        let sessionConfiguration = URLSessionConfiguration.ephemeral
        sessionConfiguration.protocolClasses = [LearningSharedPreviewProtocol.self]
        return OpenAICompatibleClient(
            configuration: configuration,
            urlSession: URLSession(configuration: sessionConfiguration)
        )
    }
}

private final class LearningSharedPreviewProtocol: URLProtocol, @unchecked Sendable {
    override class func canInit(with request: URLRequest) -> Bool { true }

    override class func canonicalRequest(for request: URLRequest) -> URLRequest { request }

    override func startLoading() {
        do {
            guard let url = request.url, url.host == "learning-preview.invalid",
                  let body = request.httpBody ?? bodyFromStream(),
                  let requestBody = try? JSONDecoder().decode(OpenAIChatRequest.self, from: body),
                  let user = requestBody.messages.last?.content,
                  let response = HTTPURLResponse(
                    url: url, statusCode: 200, httpVersion: nil, headerFields: ["Content-Type": "application/json"]
                  )
            else { throw URLError(.badServerResponse) }

            let result: [String: Any]
            if requestBody.messages.first?.content.contains("follow-up chatbot") == true {
                result = ["answer": Self.followUpAnswer(for: user)]
            } else {
                result = Self.lesson(for: user)
            }
            let completion = try JSONSerialization.data(withJSONObject: result)
            let data = try JSONSerialization.data(withJSONObject: [
                "choices": [["message": ["role": "assistant", "content": String(decoding: completion, as: UTF8.self)]]]
            ])
            client?.urlProtocol(self, didReceive: response, cacheStoragePolicy: .notAllowed)
            client?.urlProtocol(self, didLoad: data)
            client?.urlProtocolDidFinishLoading(self)
        } catch {
            client?.urlProtocol(self, didFailWithError: error)
        }
    }

    override func stopLoading() {}

    private func bodyFromStream() -> Data? {
        guard let stream = request.httpBodyStream else { return nil }
        stream.open()
        defer { stream.close() }
        var result = Data()
        var buffer = [UInt8](repeating: 0, count: 4096)
        while true {
            let count = stream.read(&buffer, maxLength: buffer.count)
            if count < 0 { return nil }
            if count == 0 { return result }
            result.append(contentsOf: buffer.prefix(count))
        }
    }

    private static func followUpAnswer(for prompt: String) -> String {
        let examples = [
            ("steep", "a steep hill 是「陡峭的山坡」，a steep price 则表示「很高的价格」。"),
            ("set aside", "set aside 表示「留出」。例如，set aside ten minutes 就是「留出十分钟」。"),
            ("lantern", "lantern 是「灯笼」或「提灯」。例如，We hung a lantern by the door.（我们在门口挂了一盏灯笼。）")
        ]
        let current = prompt.components(separatedBy: "\n\nPrevious follow-up turns:")[0]
        for part in current.components(separatedBy: "\n\nAnchored context:") {
            if let sample = examples.first(where: { part.localizedCaseInsensitiveContains($0.0) }) {
                return "离线示例 · " + sample.1
            }
        }
        return "离线预览支持 steep、set aside 和 lantern。试试问「What does steep mean?」。"
    }

    private static func lesson(for text: String) -> [String: Any] {
        let expression: String
        let meaning: String
        let summary: String
        switch text {
        case LearningSharedPreview.examples[0]:
            (expression, meaning, summary) = ("set aside", "留出时间", "玛雅留出二十分钟读书。")
        case LearningSharedPreview.examples[1]:
            (expression, meaning, summary) = ("set aside", "留出资金", "我们留出了一些钱用于维修。")
        case LearningSharedPreview.examples[2]:
            (expression, meaning, summary) = ("set aside", "留出、预留", "为某个目的预留时间或资金。")
        case LearningSharedPreview.examples[3]:
            (expression, meaning, summary) = ("steep", "陡峭的", "陡峭的。也可形容价格过高或涨幅很大。")
        default:
            return ["title": "离线试用", "summary": "请从「模拟划词」中选择示例，再点击翻译。", "rows": []]
        }
        let word = expression == "steep"
        return [
            "title": word ? "查词" : "翻译",
            "summary": summary,
            "chips": [String](),
            "rows": word
                ? [["label": "释义", "value": summary], ["label": "词性", "value": "形容词"]]
                : [["label": "释义", "value": meaning], ["label": "原文", "value": text]],
            "defaultCollectionItem": ["title": expression, "note": meaning, "type": word ? "英文" : "短语"]
        ]
    }
}
