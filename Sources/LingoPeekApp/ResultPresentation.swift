import Foundation
import LingobarCore

extension LingobarResult {
    var isLegacyError: Bool {
        title == "出错" && sideTitle == "恢复" && moreActionTitle == "重试"
    }

    /// Drop unsupported model suggestions before writing the history snapshot.
    func checkingExpressions(in source: String) -> Self {
        let expressions = ReadingExpression.extract(from: self, source: source)
        var result = self
        result.learningInsights.phrases = expressions.map { GrammarPhrase(en: $0.title, zh: $0.meaning) }
        if let primary = expressions.first {
            result.defaultCollectionItem = primary.item
            result.defaultCollectionTitle = primary.title
        } else if let item = defaultCollectionItem, ["短语", "句型", "常用语", "固定搭配"].contains(item.type) {
            result.defaultCollectionItem = .init(title: source, note: summary, type: "文本")
            result.defaultCollectionTitle = source
        }
        return result
    }
}

/// The same primary text drives the first line of the result and its Copy button.
struct ResultPresentation {
    let primaryText: String
    let rows: [LingobarRow]

    init(result: LingobarResult, action: LanguageAction?, singleWord: Bool) {
        let available = result.rows.filter { !$0.value.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty }
        switch action {
        case .nuance:
            primaryText = result.summary
            rows = Self.unique(available.filter { $0.label != "原文" && $0.value != result.summary })
        case .rewrite:
            let primary = available.first { Self.isRewritePrimaryLabel($0.label) }
            let rewriteSummaryLooksLikeMetaText = result.summary.range(of: #"\p{Han}"#, options: .regularExpression) != nil
            let fallback = rewriteSummaryLooksLikeMetaText || result.summary.isEmpty ? available.first?.value : nil
            let text = primary?.value ?? fallback ?? result.summary
            primaryText = text
            rows = Self.unique(available.filter { $0.value != text })
        case .translate:
            if singleWord, let definition = available.first(where: { $0.label == "释义" }) {
                primaryText = definition.value
                rows = [definition]
                return
            }
            let translations = ["通用", "书面", "意译"].compactMap { label in
                available.first { $0.label == label }
            }
            var candidates = translations.isEmpty ? available.filter {
                !["原文", "重点", "语感", "说明", "备注"].contains($0.label)
            } : translations
            if !result.summary.isEmpty, !candidates.contains(where: { $0.label == "通用" }) {
                candidates.insert(LingobarRow("译文", result.summary), at: 0)
            }
            rows = Self.unique(candidates)
            primaryText = rows.first?.value ?? result.summary
        case .examples:
            let lead = result.summary.trimmingCharacters(in: .whitespacesAndNewlines)
            let leadRow = available.first { $0.value.trimmingCharacters(in: .whitespacesAndNewlines) == lead }
            rows = Self.unique((lead.isEmpty ? [] : [leadRow ?? LingobarRow("例句", lead)]) + available)
            primaryText = rows.first?.value ?? ""
        default:
            primaryText = result.summary
            rows = result.rows
        }
    }

    private static func unique(_ rows: [LingobarRow]) -> [LingobarRow] {
        var seen = Set<String>()
        return rows.filter { seen.insert($0.value.trimmingCharacters(in: .whitespacesAndNewlines)).inserted }
    }

    private static func isRewritePrimaryLabel(_ label: String) -> Bool {
        let normalized = label.trimmingCharacters(in: .whitespacesAndNewlines).lowercased()
        return ["主要", "主改写", "主版本", "推荐"].contains { normalized.contains($0) }
            || normalized.range(of: #"\b(primary|main|natural)\b"#, options: .regularExpression) != nil
    }
}

enum ResultIssue: Equatable {
    case edited
    case serviceChanged
    case cancelled
    case unavailable(String)
    case failure(String, needsSettings: Bool)

    var isStale: Bool { self == .edited || self == .serviceChanged }

    var title: String {
        switch self {
        case .edited: "原文已修改"
        case .serviceChanged: "AI 服务已更改"
        case .cancelled: "已取消生成"
        case .unavailable: "这个动作不适用于当前文本"
        case .failure(_, true): "请检查 AI 设置"
        case .failure: "暂时没有生成结果"
        }
    }

    var message: String {
        switch self {
        case .edited: "重新生成后，就可以复制、收藏或追问新结果。"
        case .serviceChanged: "重新生成会把当前原文发给新选择的 AI 服务。"
        case .cancelled: "原文已保留，可以重新生成。"
        case let .unavailable(message), let .failure(message, _): message
        }
    }
}

/// A form suitable for review, paired with the learner's actual wording.
/// The display, audio and collection controls all use this validated match.
struct ReadingExpression: Identifiable, Equatable {
    let title: String
    let wording: String
    let meaning: String
    let type: String

    var id: String { CorpusExpression.key(for: title) }
    var item: DefaultCollectionItem { .init(title: title, note: meaning, type: type) }
    var fragment: LingobarCollectionFragment {
        .init(title: title, note: meaning, type: type, rows: [.init("释义", meaning)])
    }

    static func extract(from result: LingobarResult, source: String) -> [Self] {
        var candidates: [DefaultCollectionItem] = []
        if let item = result.defaultCollectionItem, ["短语", "句型", "常用语", "固定搭配"].contains(item.type) {
            candidates.append(item)
        }
        candidates += result.learningInsights.phrases.prefix(4).map {
            DefaultCollectionItem(title: $0.en, note: $0.zh, type: "短语")
        }
        var matches: [Self] = []
        for candidate in candidates {
            let key = candidate.title.trimmingCharacters(in: .whitespacesAndNewlines)
            guard key.count <= 120, key.split(whereSeparator: \.isWhitespace).count >= 2,
                  key.range(of: #"\p{Latin}"#, options: .regularExpression) != nil,
                  key.range(of: #"\p{Han}"#, options: .regularExpression) == nil,
                  let meaning = CorpusExpression.studyMeaning(candidate.note, for: key),
                  let occurrence = ExpressionMatcher.occurrences(in: source, expression: key).first,
                  let start = occurrence.first?.lowerBound, let end = occurrence.last?.upperBound else { continue }
            let pattern = ExpressionMatcher.isPattern(key)
            let title = ExpressionMatcher.canonicalExpression(key)
            let match = Self(
                title: title,
                wording: String(source[start..<end]),
                meaning: meaning,
                type: pattern || candidate.type == "句型" ? "句型" : (candidate.type == "常用语" ? "常用语" : "短语")
            )
            guard !matches.contains(where: { $0.id == match.id }) else { continue }
            matches.append(match)
            if matches.count == 2 { break }
        }
        return matches
    }
}

/// A local annotation on a returned alternative. Never part of the result
/// snapshot, conversation context or outbound model request.
struct FamiliarRewrite: Equatable, Sendable {
    let row: LingobarRow
    let expression: String

    private static let types: Set<String> = ["短语", "词组", "固定搭配", "搭配", "常用语", "phrase", "collocation"]
    private static let functionWords: Set<String> = [
        "a", "an", "the", "of", "to", "at", "by", "in", "for", "on", "as", "and", "or", "i",
        "is", "was", "are", "were", "it", "that", "this", "he", "she", "we", "you", "they"
    ]

    static func match(alternatives: [LingobarRow], saved: [SavedPhrase]) -> Self? {
        guard !alternatives.isEmpty else { return nil }
        var keys = Set<String>()
        for phrase in saved where types.contains(phrase.type.lowercased()) && phrase.title.utf8.count <= 160 {
            guard !Task.isCancelled else { return nil }
            let key = CorpusExpression.familyKey(for: phrase.title)
            let words = key.split(separator: " ")
            guard (2...8).contains(words.count), words.contains(where: { !functionWords.contains(String($0)) }) else { continue }
            keys.insert(key)
        }
        guard !keys.isEmpty else { return nil }

        // Look up the bounded word groups in the returned English, avoiding
        // a separate regex scan of every alternative for every saved entry.
        for row in alternatives.prefix(8) {
            guard !Task.isCancelled else { return nil }
            let text = CorpusExpression.key(for: String(row.value.prefix(1200)))
            let words = text.split { !$0.isLetter && !$0.isNumber && $0 != "'" && $0 != "-" }
            guard words.count >= 2 else { continue }
            for width in stride(from: min(words.count, 8), through: 2, by: -1) {
                for start in 0...(words.count - width) {
                    let key = ExpressionMatcher.canonicalExpression(words[start..<(start + width)].joined(separator: " "))
                    guard keys.contains(key), !ExpressionMatcher.ranges(in: row.value, expression: key).isEmpty else { continue }
                    return Self(row: row, expression: key)
                }
            }
        }
        return nil
    }
}
