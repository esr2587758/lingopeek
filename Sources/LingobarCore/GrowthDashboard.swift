import Foundation

public struct GrowthSource: Equatable, Identifiable, Sendable {
    public enum Kind: String, Sendable {
        case corpus
        case collection
        case history
    }

    public struct ID: Hashable, Sendable {
        public let kind: Kind
        public let recordID: UUID

        public init(kind: Kind, recordID: UUID) {
            self.kind = kind
            self.recordID = recordID
        }
    }

    public let id: ID
    public let text: String
    public let detail: String
    public let lastSeenAt: Date?

    public init(id: ID, text: String, detail: String = "", lastSeenAt: Date? = nil) {
        self.id = id
        self.text = text
        self.detail = detail
        self.lastSeenAt = lastSeenAt
    }
}

public struct GrowthEvent: Equatable, Identifiable, Sendable {
    public enum SelfRating: Equatable, Sendable {
        case forgot
        case unsure
        case remembered
        case fluent
    }

    public enum Activity: Equatable, Sendable {
        case encounter(sourceID: GrowthSource.ID?)
        case review(cardID: UUID, sourceID: GrowthSource.ID?, rating: SelfRating?, isCorrect: Bool?)
    }

    public let id: UUID
    public let occurredAt: Date
    public let activity: Activity
    public let expressionKey: String?

    public init(id: UUID, occurredAt: Date, activity: Activity, expressionKey: String? = nil) {
        self.id = id
        self.occurredAt = occurredAt
        self.activity = activity
        self.expressionKey = expressionKey
    }
}

public struct GrowthDashboard: Equatable, Sendable {
    public struct Day: Equatable, Identifiable, Sendable {
        public let id: Date
        public fileprivate(set) var encounters = 0
        public fileprivate(set) var reviews = 0
    }

    public struct Tally: Equatable, Sendable {
        public fileprivate(set) var successes = 0
        public fileprivate(set) var total = 0

        public var fraction: Double? {
            guard total > 0 else { return nil }
            return Double(successes) / Double(total)
        }
    }

    public struct ForgottenItem: Equatable, Identifiable, Sendable {
        public let id: UUID
        public let source: GrowthSource
        public let count: Int
        public let lastForgotAt: Date
    }

    public let dueCount: Int
    public let calendar: Calendar
    public let days: [Day]
    public let encounterCount: Int
    public let reviewCount: Int
    public let selfRecall: Tally
    public let distinctRecall: Tally
    public let objectiveAccuracy: Tally
    public let repeatedlyForgotten: [ForgottenItem]
    public let recentSources: [GrowthSource]

    public init(
        dueCount: Int,
        events: [GrowthEvent],
        sources: [GrowthSource],
        now: Date = .now,
        calendar: Calendar = .current
    ) {
        self.dueCount = max(0, dueCount)
        self.calendar = calendar
        let today = calendar.startOfDay(for: now)
        var days = (-6...0)
            .compactMap { calendar.date(byAdding: .day, value: $0, to: today) }
            .map { Day(id: calendar.startOfDay(for: $0)) }
        let firstDay = days.first?.id ?? today
        let dayIndices = Dictionary(uniqueKeysWithValues: days.enumerated().map { ($0.element.id, $0.offset) })
        let sourcesByID = Dictionary(sources.map { ($0.id, $0) }, uniquingKeysWith: { first, _ in first })
        var eventIDs: Set<UUID> = []
        var selfRecall = Tally()
        var latestRatings: [String: (date: Date, remembered: Bool)] = [:]
        var objectiveAccuracy = Tally()
        var latestEncounters = sourcesByID.compactMapValues { source in
            source.lastSeenAt.flatMap { $0 <= now ? $0 : nil }
        }
        var forgottenCards: [UUID: (count: Int, lastAt: Date, sourceID: GrowthSource.ID?)] = [:]

        for event in events where event.occurredAt <= now {
            guard eventIDs.insert(event.id).inserted else { continue }
            let dayIndex = event.occurredAt >= firstDay
                ? dayIndices[calendar.startOfDay(for: event.occurredAt)]
                : nil
            switch event.activity {
            case let .encounter(sourceID):
                if let sourceID, sourcesByID[sourceID] != nil {
                    latestEncounters[sourceID] = max(latestEncounters[sourceID] ?? .distantPast, event.occurredAt)
                }
                if let dayIndex {
                    days[dayIndex].encounters += 1
                }
            case let .review(cardID, sourceID, rating, isCorrect):
                if rating == .forgot {
                    let previous = forgottenCards[cardID]
                    if var previous, previous.lastAt > event.occurredAt {
                        previous.count += 1
                        forgottenCards[cardID] = previous
                    } else {
                        forgottenCards[cardID] = ((previous?.count ?? 0) + 1, event.occurredAt, sourceID)
                    }
                }
                guard let dayIndex else { continue }
                days[dayIndex].reviews += 1
                if let rating {
                    selfRecall.total += 1
                    let remembered = rating == .remembered || rating == .fluent
                    if remembered { selfRecall.successes += 1 }
                    if let key = event.expressionKey {
                        let family = CorpusExpression.familyKey(for: key)
                        if !family.isEmpty, event.occurredAt >= (latestRatings[family]?.date ?? .distantPast) {
                            latestRatings[family] = (event.occurredAt, remembered)
                        }
                    }
                }
                if let isCorrect {
                    objectiveAccuracy.total += 1
                    if isCorrect {
                        objectiveAccuracy.successes += 1
                    }
                }
            }
        }

        self.days = days
        self.encounterCount = days.reduce(0) { $0 + $1.encounters }
        self.reviewCount = days.reduce(0) { $0 + $1.reviews }
        self.selfRecall = selfRecall
        self.distinctRecall = Tally(successes: latestRatings.values.filter(\.remembered).count, total: latestRatings.count)
        self.objectiveAccuracy = objectiveAccuracy
        self.repeatedlyForgotten = forgottenCards.compactMap { cardID, value in
            guard value.count >= 2, let sourceID = value.sourceID, let source = sourcesByID[sourceID] else {
                return nil
            }
            return ForgottenItem(id: cardID, source: source, count: value.count, lastForgotAt: value.lastAt)
        }.sorted {
            if $0.count != $1.count { return $0.count > $1.count }
            if $0.lastForgotAt != $1.lastForgotAt { return $0.lastForgotAt > $1.lastForgotAt }
            return $0.id.uuidString < $1.id.uuidString
        }
        self.recentSources = sourcesByID.values.sorted {
            let lhsDate = latestEncounters[$0.id] ?? .distantPast
            let rhsDate = latestEncounters[$1.id] ?? .distantPast
            if lhsDate != rhsDate { return lhsDate > rhsDate }
            if $0.id.kind != $1.id.kind { return $0.id.kind.rawValue < $1.id.kind.rawValue }
            return $0.id.recordID.uuidString < $1.id.recordID.uuidString
        }
    }
}
