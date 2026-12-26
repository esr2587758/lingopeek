import Foundation

public enum ReviewRating: String, CaseIterable, Codable, Sendable {
    case forgot
    case vague
    case remembered
    case fluent
}

public enum ReviewSourceKind: String, Codable, Sendable {
    case corpus
    case collection
    case history
}

public struct ReviewSourceKey: Codable, Hashable, Sendable {
    public let kind: ReviewSourceKind
    public let id: UUID

    public init(kind: ReviewSourceKind, id: UUID) {
        self.kind = kind
        self.id = id
    }
}

public struct ReviewContext: Codable, Equatable, Sendable {
    public let sentence: String
    public let meaning: String
    public let sources: [ReviewSourceKey]

    public init(sentence: String, meaning: String = "", sources: [ReviewSourceKey] = []) {
        self.sentence = sentence.trimmingCharacters(in: .whitespacesAndNewlines)
        self.meaning = meaning.trimmingCharacters(in: .whitespacesAndNewlines)
        self.sources = sources
    }
}

public struct ReviewMaterial: Codable, Equatable, Sendable {
    public let source: ReviewSourceKey
    public let expression: String
    public let expressionKey: String
    public let originalSentence: String
    public let meaning: String
    public let contexts: [ReviewContext]
    public let dependencies: [ReviewSourceKey]

    public init(
        source: ReviewSourceKey,
        expression: String,
        expressionKey: String? = nil,
        originalSentence: String,
        meaning: String = "",
        contexts: [ReviewContext] = [],
        dependencies: [ReviewSourceKey] = []
    ) {
        let expression = expression.trimmingCharacters(in: .whitespacesAndNewlines)
        let originalSentence = originalSentence.trimmingCharacters(in: .whitespacesAndNewlines)
        self.source = source
        self.expression = expression
        self.expressionKey = Self.normalizedExpressionKey(expressionKey ?? expression)
        self.originalSentence = originalSentence
        self.meaning = meaning.trimmingCharacters(in: .whitespacesAndNewlines)
        var seenSentences = Set([Self.normalizedExpressionKey(self.originalSentence)])
        self.contexts = contexts.filter { context in
            let key = Self.normalizedExpressionKey(context.sentence)
            return !key.isEmpty && seenSentences.insert(key).inserted
        }
        self.dependencies = dependencies
    }

    public var sourceKeys: Set<ReviewSourceKey> {
        Set([source] + dependencies + contexts.flatMap(\.sources))
    }

    public static func normalizedExpressionKey(_ text: String) -> String {
        text.precomposedStringWithCanonicalMapping
            .folding(options: [.caseInsensitive, .widthInsensitive], locale: Locale(identifier: "en_US_POSIX"))
            .replacingOccurrences(of: "’", with: "'")
            .split(whereSeparator: \.isWhitespace)
            .joined(separator: " ")
            .precomposedStringWithCanonicalMapping
    }
}

/// A civil date that stays the same when the system time zone changes.
public struct ReviewDay: Codable, Comparable, Sendable {
    public let year: Int
    public let month: Int
    public let day: Int

    public init(containing date: Date, calendar: Calendar = .current) {
        let components = Self.gregorian(calendar).dateComponents([.year, .month, .day], from: date)
        year = components.year ?? 1
        month = components.month ?? 1
        day = components.day ?? 1
    }

    public static func < (lhs: Self, rhs: Self) -> Bool {
        (lhs.year, lhs.month, lhs.day) < (rhs.year, rhs.month, rhs.day)
    }

    public func date(in calendar: Calendar = .current) -> Date? {
        Self.gregorian(calendar).date(from: DateComponents(year: year, month: month, day: day))
    }

    fileprivate static func gregorian(_ calendar: Calendar) -> Calendar {
        var gregorian = Calendar(identifier: .gregorian)
        gregorian.timeZone = calendar.timeZone
        return gregorian
    }
}

public enum ReviewSchedule {
    public static let sessionLimit = 8

    public static func intervalDays(previous: Int, rating: ReviewRating) -> Int {
        let previous = min(max(previous, 0), 365)
        return switch rating {
        case .forgot: 1
        case .vague: max(2, previous / 2)
        case .remembered: min(365, max(3, previous * 2))
        case .fluent: min(365, max(7, previous * 3))
        }
    }

    public static func dueDay(after date: Date, intervalDays: Int, calendar: Calendar = .current) -> ReviewDay {
        let calendar = ReviewDay.gregorian(calendar)
        let start = calendar.startOfDay(for: date)
        let due = calendar.date(byAdding: .day, value: intervalDays, to: start) ?? start
        return ReviewDay(containing: due, calendar: calendar)
    }
}
