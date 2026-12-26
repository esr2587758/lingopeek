import CryptoKit
import Foundation

public enum CorpusExpression {
    public static func key(for text: String) -> String {
        text.precomposedStringWithCanonicalMapping
            .folding(options: [.caseInsensitive, .widthInsensitive], locale: Locale(identifier: "en_US_POSIX"))
            .replacingOccurrences(of: "’", with: "'")
            .split(whereSeparator: \.isWhitespace)
            .joined(separator: " ")
            .precomposedStringWithCanonicalMapping
    }

    public static func id(for text: String) -> UUID {
        stableID(namespace: "expression", parts: [key(for: text)])
    }

    // A selection without an explicit word/phrase label is only a candidate when short.
    fileprivate static func accepts(_ text: String, explicit: Bool = false) -> Bool {
        let key = key(for: text)
        let range = NSRange(key.startIndex..<key.endIndex, in: key)
        return key.utf8.count <= 240
            && key.split(separator: " ").count <= (explicit ? 12 : 5)
            && expressionPattern.firstMatch(in: key, range: range) != nil
    }

    private static let expressionPattern = try! NSRegularExpression(
        pattern: #"^[\p{Latin}][\p{Latin}\p{M}]*(?:['-][\p{Latin}][\p{Latin}\p{M}]*)*(?: [\p{Latin}][\p{Latin}\p{M}]*(?:['-][\p{Latin}][\p{Latin}\p{M}]*)*)*$"#
    )

    fileprivate static func occurs(_ expression: String, in sourceText: String) -> Bool {
        let token = NSRegularExpression.escapedPattern(for: key(for: expression))
        let pattern = #"(?<![\p{Latin}\p{M}\p{N}])(?<![\p{Latin}\p{M}]['-])"# + token
            + #"(?![\p{Latin}\p{M}\p{N}])(?!['-][\p{Latin}\p{M}])"#
        return key(for: sourceText).range(of: pattern, options: .regularExpression) != nil
    }

    fileprivate static func stableID(namespace: String, parts: [String]) -> UUID {
        let input = ([namespace] + parts).map { "\($0.utf8.count):\($0)" }.joined()
        var bytes = Array(SHA256.hash(data: Data(input.utf8)).prefix(16))
        bytes[6] = (bytes[6] & 0x0F) | 0x80
        bytes[8] = (bytes[8] & 0x3F) | 0x80
        return UUID(uuid: (
            bytes[0], bytes[1], bytes[2], bytes[3], bytes[4], bytes[5], bytes[6], bytes[7],
            bytes[8], bytes[9], bytes[10], bytes[11], bytes[12], bytes[13], bytes[14], bytes[15]
        ))
    }
}

/// Metadata from one genuine completed selection query. The host owns persistence and
/// decides whether the query is genuine. Reading a snapshot never creates a lookup.
public struct CorpusLookup: Identifiable, Codable, Equatable, Sendable {
    public let id: UUID
    public let historyID: UUID
    public let occurredAt: Date
    public let actionID: String
    public let sourceAppName: String?
    public let expressionIDs: [UUID]

    public init(id: UUID, historyID: UUID, record: LingobarHistoryRecord) {
        self.init(
            id: id,
            historyID: historyID,
            occurredAt: record.createdAt,
            actionID: record.actionID,
            sourceAppName: record.sourceAppName,
            expressionIDs: CorpusCandidate.history(record, includeOtherSnapshots: false)
                .map { CorpusExpression.id(for: $0.expression) }
        )
    }

    public init(
        id: UUID,
        historyID: UUID,
        occurredAt: Date,
        actionID: String,
        sourceAppName: String?,
        expressionIDs: [UUID]
    ) {
        self.id = id
        self.historyID = historyID
        self.occurredAt = occurredAt
        self.actionID = actionID
        self.sourceAppName = sourceAppName
        self.expressionIDs = Array(Set(expressionIDs)).sorted { $0.uuidString < $1.uuidString }
    }
}

public enum CorpusReference: Hashable, Sendable {
    case history(UUID)
    case collection(UUID)
}

public struct CorpusContext: Identifiable, Equatable, Sendable {
    public let id: UUID
    public let sentence: String?
    public let meanings: [String]
    public let sourceAppName: String?
    public let date: Date?
    public let references: [CorpusReference]

    public var meaning: String? { meanings.first }
}

public struct CorpusEntry: Identifiable, Equatable, Sendable {
    public let id: UUID
    public let expression: String
    public let contexts: [CorpusContext]
    public let encounterCount: Int
    public let lastEncounteredAt: Date?
    public let isCollected: Bool
}

public struct CorpusRepeatHint: Identifiable, Equatable, Sendable {
    public let id: UUID
    public let expression: String
    public let previousEncounterCount: Int
    public let lastEncounteredAt: Date
}

public enum CorpusFilter: String, CaseIterable, Identifiable, Sendable {
    case all
    case repeated
    case collected
    case withContext

    public var id: String { rawValue }
}

public struct CorpusIndex: Sendable {
    public let entries: [CorpusEntry]
    private let lookupsByExpression: [UUID: [CorpusLookup]]

    public init(
        history: [LingobarHistoryRecord],
        collection: [SavedPhrase],
        lookups: [CorpusLookup] = []
    ) {
        let historyRecords = Dictionary(history.map { ($0.id, $0) }, uniquingKeysWith: { first, _ in first })
        let liveLookups = Dictionary(
            lookups.filter { historyRecords[$0.historyID] != nil }.map { ($0.id, $0) },
            uniquingKeysWith: { first, _ in first }
        ).values
        let lookupsByHistory = Dictionary(grouping: liveLookups, by: \.historyID)
        var candidates: [CorpusCandidate] = []
        var lookupIndex: [UUID: [CorpusLookup]] = [:]

        for record in historyRecords.values where record.sourceAppName != "输入模式" {
            let historyCandidates = CorpusCandidate.history(record)
            let recordLookups = lookupsByHistory[record.id, default: []]
            let isLegacyEncounter = recordLookups.isEmpty && record.usesLearningLookupLedger != true
            candidates.append(contentsOf: historyCandidates.map { candidate in
                var candidate = candidate
                candidate.encounterCount = isLegacyEncounter ? 1 : 0
                candidate.lastEncounteredAt = isLegacyEncounter ? record.createdAt : nil
                return candidate
            })
            let candidatesByID = Dictionary(uniqueKeysWithValues: historyCandidates.map {
                (CorpusExpression.id(for: $0.expression), $0)
            })
            for lookup in recordLookups {
                for expressionID in Set(lookup.expressionIDs) {
                    guard var candidate = candidatesByID[expressionID] else { continue }
                    candidate.sourceAppName = CorpusCandidate.knownSource(lookup.sourceAppName)
                    candidate.date = lookup.occurredAt
                    candidate.encounterCount = 1
                    candidate.lastEncounteredAt = lookup.occurredAt
                    candidates.append(candidate)
                    lookupIndex[expressionID, default: []].append(lookup)
                }
            }
        }
        var collectedIDs: Set<UUID> = []
        for phrase in collection where collectedIDs.insert(phrase.id).inserted {
            if let candidate = CorpusCandidate.collection(phrase) {
                candidates.append(candidate)
            }
        }

        self.lookupsByExpression = lookupIndex
        self.entries = Dictionary(grouping: candidates, by: { CorpusExpression.key(for: $0.expression) })
            .map { key, candidates in
                Self.entry(key: key, candidates: candidates.sorted(by: CorpusCandidate.newerFirst))
            }
            .sorted { first, second in
                let firstDate = first.lastEncounteredAt ?? first.contexts.first?.date ?? .distantPast
                let secondDate = second.lastEncounteredAt ?? second.contexts.first?.date ?? .distantPast
                return firstDate == secondDate
                    ? CorpusExpression.key(for: first.expression) < CorpusExpression.key(for: second.expression)
                    : firstDate > secondDate
            }
    }

    public func filtered(query: String, filter: CorpusFilter = .all) -> [CorpusEntry] {
        let key = CorpusExpression.key(for: query)
        return entries.filter { entry in
            switch filter {
            case .all: break
            case .repeated: guard entry.encounterCount > 1 else { return false }
            case .collected: guard entry.isCollected else { return false }
            case .withContext: guard entry.contexts.contains(where: { $0.sentence != nil }) else { return false }
            }

            guard !key.isEmpty else { return true }
            if CorpusExpression.key(for: entry.expression).contains(key) { return true }
            return entry.contexts.contains { context in
                ([context.sentence, context.sourceAppName].compactMap { $0 } + context.meanings).contains {
                    CorpusExpression.key(for: $0).contains(key)
                }
            }
        }
    }

    /// A pending genuine query may show prior events. Legacy merged history and
    /// collection alone never trigger the prompt. Use the current UUID to exclude it.
    public func repeatHint(for expression: String, excluding currentLookupID: UUID? = nil) -> CorpusRepeatHint? {
        let id = CorpusExpression.id(for: expression)
        let earlierLookups = lookupsByExpression[id, default: []].filter { $0.id != currentLookupID }
        guard let latest = earlierLookups.map(\.occurredAt).max() else { return nil }
        let storedExpression = entries.first { $0.id == id }?.expression ?? expression
        return CorpusRepeatHint(
            id: id,
            expression: storedExpression,
            previousEncounterCount: earlierLookups.count,
            lastEncounteredAt: latest
        )
    }

    private static func entry(key: String, candidates: [CorpusCandidate]) -> CorpusEntry {
        let groups = Dictionary(grouping: candidates) { candidate in
            CorpusExpression.stableID(
                namespace: "context",
                parts: [key, candidate.sentence ?? "", candidate.sourceAppName ?? ""]
            )
        }
        let contexts = groups.map { id, group in
            let first = group[0]
            var meanings: [String] = []
            var references: [CorpusReference] = []
            for candidate in group {
                for meaning in candidate.meanings where !meanings.contains(meaning) {
                    meanings.append(meaning)
                }
                if !references.contains(candidate.reference) {
                    references.append(candidate.reference)
                }
            }
            return CorpusContext(
                id: id,
                sentence: first.sentence,
                meanings: meanings,
                sourceAppName: first.sourceAppName,
                date: first.date,
                references: references
            )
        }
        .sorted { first, second in
            let firstDate = first.date ?? .distantPast
            let secondDate = second.date ?? .distantPast
            return firstDate == secondDate ? first.id.uuidString < second.id.uuidString : firstDate > secondDate
        }
        return CorpusEntry(
            id: CorpusExpression.id(for: key),
            expression: candidates[0].expression,
            contexts: contexts,
            encounterCount: candidates.reduce(0) { $0 + $1.encounterCount },
            lastEncounteredAt: candidates.compactMap(\.lastEncounteredAt).max(),
            isCollected: candidates.contains { candidate in
                if case .collection = candidate.reference { return true }
                return false
            }
        )
    }
}

private struct CorpusCandidate {
    let expression: String
    let sentence: String?
    var meanings: [String]
    var sourceAppName: String?
    var date: Date?
    let reference: CorpusReference
    var encounterCount = 0
    var lastEncounteredAt: Date?

    static func history(
        _ record: LingobarHistoryRecord,
        includeOtherSnapshots: Bool = true
    ) -> [CorpusCandidate] {
        guard let source = nonempty(record.sourceText), record.sourceAppName != "输入模式" else { return [] }
        var candidates: [String: CorpusCandidate] = [:]
        let sourceKey = CorpusExpression.key(for: source)

        func add(_ expression: String, meaning: String?, explicit: Bool) {
            guard let expression = nonempty(expression),
                  CorpusExpression.accepts(expression, explicit: explicit),
                  CorpusExpression.occurs(expression, in: source) else { return }
            let key = CorpusExpression.key(for: expression)
            var candidate = candidates[key] ?? CorpusCandidate(
                expression: expression,
                sentence: key == sourceKey ? nil : source,
                meanings: [],
                sourceAppName: knownSource(record.sourceAppName),
                date: record.createdAt,
                reference: .history(record.id)
            )
            if let meaning = nonempty(meaning),
               CorpusExpression.key(for: meaning) != key,
               !candidate.meanings.contains(meaning) {
                candidate.meanings.append(meaning)
            }
            candidates[key] = candidate
        }

        let additionalKeys = includeOtherSnapshots ? record.resultSnapshots.keys.sorted() : []
        let snapshots = [record.resultSnapshot] + additionalKeys
            .filter { $0 != record.actionID }
            .compactMap { record.resultSnapshots[$0]?.result }
        for result in snapshots {
            if let item = result.defaultCollectionItem {
                let explicit = wordOrPhraseTypes.contains(normalizedType(item.type))
                if explicit || CorpusExpression.key(for: item.title) == sourceKey {
                    add(item.title, meaning: item.note, explicit: explicit)
                }
            }
            for collocation in result.learningInsights.collocations {
                add(collocation.phrase, meaning: nonempty(collocation.zh) ?? collocation.note, explicit: true)
            }
            for phrase in result.learningInsights.phrases {
                add(phrase.en, meaning: phrase.zh, explicit: true)
            }
        }

        if candidates.isEmpty || candidates[sourceKey] != nil {
            let isTranslation = record.action == .translate && record.actionID == LanguageAction.translate.actionID
            let meaning = isTranslation ? nonempty(record.note) ?? record.resultSnapshot.summary : nil
            add(source, meaning: meaning, explicit: false)
        }
        return Array(candidates.values)
    }

    static func collection(_ phrase: SavedPhrase) -> CorpusCandidate? {
        let type = normalizedType(phrase.type)
        guard let expression = nonempty(phrase.title),
              wordOrPhraseTypes.contains(type) || textTypes.contains(type),
              CorpusExpression.accepts(expression, explicit: wordOrPhraseTypes.contains(type)) else { return nil }
        let key = CorpusExpression.key(for: expression)
        let sentence = nonempty(phrase.sourceText).flatMap { source in
            CorpusExpression.key(for: source) == key ? nil : source
        }
        let meaning = nonempty(phrase.note).flatMap { CorpusExpression.key(for: $0) == key ? nil : $0 }
        return CorpusCandidate(
            expression: expression,
            sentence: sentence,
            meanings: meaning.map { [$0] } ?? [],
            sourceAppName: knownSource(phrase.sourceAppName),
            date: phrase.createdAt,
            reference: .collection(phrase.id)
        )
    }

    static func knownSource(_ value: String?) -> String? {
        guard let value = nonempty(value), !["Lingobar", "当前 App", "输入模式"].contains(value) else { return nil }
        return value
    }

    static func newerFirst(_ first: CorpusCandidate, _ second: CorpusCandidate) -> Bool {
        let firstDate = first.date ?? .distantPast
        let secondDate = second.date ?? .distantPast
        if firstDate != secondDate { return firstDate > secondDate }
        if first.reference != second.reference {
            switch (first.reference, second.reference) {
            case (.history(let lhs), .history(let rhs)), (.collection(let lhs), .collection(let rhs)):
                return lhs.uuidString < rhs.uuidString
            case (.history, .collection):
                return true
            case (.collection, .history):
                return false
            }
        }
        return (first.sourceAppName ?? "") < (second.sourceAppName ?? "")
    }

    private static let wordOrPhraseTypes: Set<String> = [
        "单词", "词", "词汇", "词组", "短语", "搭配", "固定搭配", "word", "phrase", "collocation"
    ]
    private static let textTypes: Set<String> = ["文本", "原文", "英文", "text"]

    private static func normalizedType(_ type: String) -> String {
        CorpusExpression.key(for: type)
    }

    private static func nonempty(_ value: String?) -> String? {
        guard let value = value?.trimmingCharacters(in: .whitespacesAndNewlines), !value.isEmpty else { return nil }
        return value
    }
}
