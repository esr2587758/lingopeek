import Foundation
import LingobarCore

enum LearningSharedPreview {
    static let examples = [
        "Maya set aside twenty minutes to read.",
        "We set aside some money for repairs.",
        "set aside",
        "steep",
        "I wouldn’t count on it.",
        "The update we were counting on to fix the issue ended up making it worse.",
        "Can we put it off until Friday?"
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
            let system = requestBody.messages.first?.content ?? ""
            if system.contains("follow-up chatbot") {
                result = ["answer": Self.followUpAnswer(for: user)]
            } else if let reading = Self.readingLesson(for: user, nuance: system.contains("English usage coach")) {
                result = reading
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
            ("count on", "count on 表示指望。I wouldn’t count on it. 是在提醒对方最好另作打算。"),
            ("ended up", "end up doing 说的是最后的结果。We ended up walking home.（我们最后走回了家。）"),
            ("put it off", "put off 表示推迟。用 it 指代这件事时，把 it 放在 put 和 off 之间。"),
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

    private static func readingLesson(for text: String, nuance: Bool) -> [String: Any]? {
        let summary: String
        let tone: String
        let contrast: String
        let situation: String
        let phrases: [[String: String]]
        switch CorpusExpression.key(for: text) {
        case "i wouldn't count on it.":
            summary = "我看悬，最好别指望这件事。"
            tone = "委婉地提醒对方另作打算，未必是在断言事情一定办不成。"
            contrast = "I’m not sure. 只表达不确定，少了提醒对方别依赖这个结果的意味。"
            situation = "I wouldn’t count on hearing back today. 今天恐怕等不到回音了。"
            phrases = [["en": "count on", "zh": "指望、依靠"]]
        case CorpusExpression.key(for: LearningSharedPreview.examples[5]):
            summary = "原本指望这次更新能解决问题，结果反而更糟了。"
            tone = "原先的期待和最后的结果相反，话里带着失望。"
            contrast = "The update made things worse. 直接说结果，省去了原先的期待。"
            situation = "The shortcut ended up costing us an hour. 走近路反而让我们多花了一小时。"
            phrases = [["en": "count on", "zh": "指望、依靠"], ["en": "end up", "zh": "结果却……，后接动词的 -ing 形式"]]
        case CorpusExpression.key(for: LearningSharedPreview.examples[6]):
            summary = "我们能推迟到周五吗？"
            tone = "在商量一个新的时间，给对方留出回应的空间。"
            contrast = "Let’s put it off until Friday. 更直接地提出建议。"
            situation = "Can we put the meeting off until Monday? 可以把会议推迟到周一吗？"
            phrases = [["en": "put off", "zh": "推迟。代词 it 放在 put 和 off 之间"]]
        case "steep" where nuance:
            summary = "要看上下文。说坡度时是「陡」，说价格时常有「贵得离谱」的意味。"
            tone = "形容价格时，steep 往往带有说话人的评价。"
            contrast = "The price is high. 只说明价格高。"
            situation = "That’s a bit steep for me. 这个价对我来说有点贵。"
            phrases = []
        case _ where nuance && LearningSharedPreview.examples.prefix(3).contains(text):
            let funds = text.contains("money")
            summary = funds ? "我们预留了一些钱用于维修。" : "set aside 表示为了某个目的特意留出时间或资源。"
            tone = "强调有意安排，通常是中性表达。"
            contrast = "save 更容易让人想到节省或存起来。"
            situation = "I set aside an hour for calls. 我专门留了一小时打电话。"
            phrases = [["en": "set aside", "zh": funds ? "预留维修费" : "特意留出"]]
        default:
            return nil
        }
        return [
            "title": nuance ? "语感" : "翻译",
            "summary": summary,
            "phrases": phrases,
            "rows": nuance ? [["label": "语气", "value": tone], ["label": "换个说法", "value": contrast],
                              ["label": "换个场景", "value": situation]] : [["label": "通用", "value": summary]]
        ]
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
