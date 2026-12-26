import Foundation

public struct ReviewCard: Codable, Identifiable, Equatable, Sendable {
    public let id: UUID
    public let material: ReviewMaterial
    public let enqueuedAt: Date
    public internal(set) var dueDay: ReviewDay
    public internal(set) var intervalDays: Int
    public internal(set) var revision: Int
    public internal(set) var isPaused: Bool

    public var attempt: ReviewAttempt { ReviewAttempt(cardID: id, revision: revision) }
}

public struct ReviewAttempt: Codable, Hashable, Sendable {
    public let cardID: UUID
    public let revision: Int
}

public struct ReviewEvent: Codable, Identifiable, Equatable, Sendable {
    public let id: UUID
    public let attempt: ReviewAttempt
    public let source: ReviewSourceKey
    public let sourceKeys: Set<ReviewSourceKey>
    public let expressionKey: String
    public let title: String
    public let occurredAt: Date
    public let rating: ReviewRating
    public let nextDueDay: ReviewDay

    public var cardID: UUID { attempt.cardID }
}

public struct ReviewSnapshot: Codable, Equatable, Sendable {
    public static let empty = ReviewSnapshot()
    fileprivate let version: Int
    public fileprivate(set) var cards: [ReviewCard]
    public fileprivate(set) var events: [ReviewEvent]

    private init() {
        version = 1
        cards = []
        events = []
    }

    public func dueCards(at date: Date = Date(), calendar: Calendar = .current) -> [ReviewCard] {
        let day = ReviewDay(containing: date, calendar: calendar)
        return cards.filter { !$0.isPaused && $0.dueDay <= day }.sorted {
            if $0.dueDay != $1.dueDay { return $0.dueDay < $1.dueDay }
            if $0.enqueuedAt != $1.enqueuedAt { return $0.enqueuedAt < $1.enqueuedAt }
            return $0.id.uuidString < $1.id.uuidString
        }
    }

    public func card(for material: ReviewMaterial) -> ReviewCard? {
        cards.first {
            $0.material.source == material.source || $0.material.expressionKey == material.expressionKey
        }
    }
}

public enum ReviewStoreError: Error, Equatable {
    case emptyExpression
    case staleAttempt
    case unsupportedVersion
}

public final class ReviewStore: Sendable {
    private static let lock = NSLock()
    private let fileURL: URL
    private let writeData: @Sendable (Data, URL) throws -> Void

    public convenience init(fileURL: URL) {
        self.init(fileURL: fileURL) { data, fileURL in
            try FileManager.default.createDirectory(at: fileURL.deletingLastPathComponent(), withIntermediateDirectories: true)
            try data.write(to: fileURL, options: .atomic)
        }
    }

    init(fileURL: URL, writeData: @escaping @Sendable (Data, URL) throws -> Void) {
        self.fileURL = fileURL
        self.writeData = writeData
    }

    public static func defaultStore() -> ReviewStore {
        let base = FileManager.default.urls(for: .applicationSupportDirectory, in: .userDomainMask)[0]
        return ReviewStore(fileURL: base.appending(path: "LingoPeek").appending(path: "learning-review.json"))
    }

    public func load() throws -> ReviewSnapshot {
        try Self.lock.withLock { try read() }
    }

    @discardableResult
    public func enqueue(_ material: ReviewMaterial, at date: Date = Date(), calendar: Calendar = .current) throws -> ReviewSnapshot {
        guard !material.expression.isEmpty, !material.expressionKey.isEmpty else { throw ReviewStoreError.emptyExpression }
        return try update { snapshot in
            guard snapshot.card(for: material) == nil else { return }
            snapshot.cards.append(ReviewCard(
                id: UUID(),
                material: material,
                enqueuedAt: date,
                dueDay: ReviewDay(containing: date, calendar: calendar),
                intervalDays: 0,
                revision: 0,
                isPaused: false
            ))
        }
    }

    @discardableResult
    public func setPaused(_ paused: Bool, for cardID: UUID) throws -> ReviewSnapshot {
        try update { snapshot in
            guard let index = snapshot.cards.firstIndex(where: { $0.id == cardID }) else { return }
            snapshot.cards[index].isPaused = paused
        }
    }

    /// Removes a card from the queue while preserving its completed review events.
    @discardableResult
    public func remove(_ cardID: UUID) throws -> ReviewSnapshot {
        try update { snapshot in snapshot.cards.removeAll { $0.id == cardID } }
    }

    /// Clears stored copies and events that depend on a deleted source.
    @discardableResult
    public func purge(source: ReviewSourceKey) throws -> ReviewSnapshot {
        try purge(sources: [source])
    }

    /// Deletes copies and past events for multiple sources in one transaction.
    @discardableResult
    public func purge(sources: Set<ReviewSourceKey>) throws -> ReviewSnapshot {
        try update { snapshot in
            snapshot.cards.removeAll { !sources.isDisjoint(with: $0.material.sourceKeys) }
            snapshot.events.removeAll { !sources.isDisjoint(with: $0.sourceKeys) }
        }
    }

    /// Clears stored copies and events for a deleted expression.
    @discardableResult
    public func purge(expressionKey: String) throws -> ReviewSnapshot {
        let key = ReviewMaterial.normalizedExpressionKey(expressionKey)
        return try update { snapshot in
            snapshot.cards.removeAll { $0.material.expressionKey == key }
            snapshot.events.removeAll { $0.expressionKey == key }
        }
    }

    @discardableResult
    public func clear() throws -> ReviewSnapshot {
        try update { $0 = .empty }
    }

    /// The first persisted rating for a card revision wins, even across restarts.
    public func score(
        _ attempt: ReviewAttempt,
        rating: ReviewRating,
        at date: Date = Date(),
        calendar: Calendar = .current
    ) throws -> (snapshot: ReviewSnapshot, event: ReviewEvent) {
        try Self.lock.withLock {
            var snapshot = try read()
            if let event = snapshot.events.first(where: { $0.attempt == attempt }) {
                return (snapshot, event)
            }
            let today = ReviewDay(containing: date, calendar: calendar)
            guard let index = snapshot.cards.firstIndex(where: { $0.attempt == attempt }),
                  !snapshot.cards[index].isPaused,
                  snapshot.cards[index].dueDay <= today else {
                throw ReviewStoreError.staleAttempt
            }
            var card = snapshot.cards[index]
            card.intervalDays = ReviewSchedule.intervalDays(previous: card.intervalDays, rating: rating)
            card.dueDay = ReviewSchedule.dueDay(after: date, intervalDays: card.intervalDays, calendar: calendar)
            card.revision += 1
            let event = ReviewEvent(
                id: UUID(),
                attempt: attempt,
                source: card.material.source,
                sourceKeys: card.material.sourceKeys,
                expressionKey: card.material.expressionKey,
                title: card.material.expression,
                occurredAt: date,
                rating: rating,
                nextDueDay: card.dueDay
            )
            snapshot.cards[index] = card
            snapshot.events.append(event)
            try write(snapshot)
            return (snapshot, event)
        }
    }

    private func update(_ mutate: (inout ReviewSnapshot) -> Void) throws -> ReviewSnapshot {
        try Self.lock.withLock {
            let current = try read()
            var updated = current
            mutate(&updated)
            if updated != current { try write(updated) }
            return updated
        }
    }

    private func read() throws -> ReviewSnapshot {
        do {
            let data = try Data(contentsOf: fileURL)
            let snapshot = try JSONDecoder().decode(ReviewSnapshot.self, from: data)
            guard snapshot.version == ReviewSnapshot.empty.version else { throw ReviewStoreError.unsupportedVersion }
            return snapshot
        } catch CocoaError.fileReadNoSuchFile {
            return .empty
        }
    }

    private func write(_ snapshot: ReviewSnapshot) throws {
        try writeData(JSONEncoder().encode(snapshot), fileURL)
    }
}
