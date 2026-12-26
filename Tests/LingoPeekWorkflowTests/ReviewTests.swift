import Foundation
import Testing
@testable import LingobarCore
@testable import LingoPeekApp

struct ReviewTests {
    @Test
    func ratingsUseDefinedIntervalsAndCaps() {
        #expect(ReviewRating.allCases.map { ReviewSchedule.intervalDays(previous: 0, rating: $0) } == [1, 2, 3, 7])
        #expect(ReviewRating.allCases.map { ReviewSchedule.intervalDays(previous: 9, rating: $0) } == [1, 4, 18, 27])
        #expect(ReviewRating.allCases.map { ReviewSchedule.intervalDays(previous: 365, rating: $0) } == [1, 182, 365, 365])
    }

    @Test
    func repeatedEnqueueAndQueueControlsPreserveTheOriginalSchedule() throws {
        let fixture = try ReviewFixture()
        defer { fixture.cleanup() }
        let store = ReviewStore(fileURL: fixture.fileURL)
        let date = try reviewDate("2026-04-16T10:00:00Z")
        let original = ReviewMaterial(
            source: ReviewSourceKey(kind: .collection, id: UUID()),
            expression: "  CAN’T　wait ",
            originalSentence: "I can’t wait for Friday."
        )
        let duplicate = ReviewMaterial(
            source: ReviewSourceKey(kind: .corpus, id: UUID()),
            expression: "can't wait",
            originalSentence: "I can't wait to go."
        )
        let initial = try store.enqueue(original, at: date)
        let card = try #require(initial.cards.first)
        #expect(try store.enqueue(duplicate, at: date).cards == initial.cards)
        #expect(try store.setPaused(true, for: card.id).dueCards(at: date).isEmpty)
        #expect(try store.enqueue(original, at: date).cards.first?.isPaused == true)
        #expect(try store.setPaused(false, for: card.id).dueCards(at: date) == [card])
        #expect(try store.remove(card.id).cards.isEmpty)
    }

    @Test
    func dueDaysFollowLocalMidnightAcrossDSTAndTravel() throws {
        let fixture = try ReviewFixture()
        defer { fixture.cleanup() }
        let store = ReviewStore(fileURL: fixture.fileURL)
        let losAngeles = try reviewCalendar("America/Los_Angeles")
        let singapore = try reviewCalendar("Asia/Singapore")
        let created = try reviewDate("2026-03-08T07:58:00Z")
        let scored = try reviewDate("2026-03-08T07:59:50Z")
        let queued = try store.enqueue(fixture.material, at: created, calendar: losAngeles)
        let attempt = try #require(queued.dueCards(at: created, calendar: losAngeles).first?.attempt)
        let result = try store.score(attempt, rating: .vague, at: scored, calendar: losAngeles)
        let beforeWestMidnight = try reviewDate("2026-03-09T06:59:59Z")
        let westMidnight = try reviewDate("2026-03-09T07:00:00Z")
        let beforeEastMidnight = try reviewDate("2026-03-08T15:59:59Z")
        let eastMidnight = try reviewDate("2026-03-08T16:00:00Z")

        #expect(result.event.nextDueDay.day == 9)
        #expect(result.event.nextDueDay.date(in: losAngeles) == westMidnight)
        #expect(result.event.nextDueDay.date(in: singapore) == eastMidnight)
        #expect(result.snapshot.dueCards(at: beforeWestMidnight, calendar: losAngeles).isEmpty)
        #expect(result.snapshot.dueCards(at: beforeEastMidnight, calendar: singapore).isEmpty)
        #expect(result.snapshot.dueCards(at: westMidnight, calendar: losAngeles).count == 1)
        #expect(result.snapshot.dueCards(at: eastMidnight, calendar: singapore).count == 1)
    }

    @Test
    func repeatScoringAcrossReopenReturnsFirstRatingAndKeepsHistory() throws {
        let fixture = try ReviewFixture()
        defer { fixture.cleanup() }
        let calendar = try reviewCalendar("UTC")
        let date = try reviewDate("2026-08-16T10:00:00Z")
        let store = ReviewStore(fileURL: fixture.fileURL)
        let queued = try store.enqueue(fixture.material, at: date, calendar: calendar)
        let original = try #require(queued.cards.first)
        let first = try store.score(original.attempt, rating: .remembered, at: date, calendar: calendar)

        let reopenedStore = ReviewStore(fileURL: fixture.fileURL)
        let nextDay = try reviewDate("2026-08-19T00:00:00Z")
        let duplicate = try reopenedStore.score(original.attempt, rating: .forgot, at: nextDay, calendar: calendar)
        #expect(duplicate.event == first.event)
        #expect(duplicate.snapshot.events == [first.event])
        let next = try #require(duplicate.snapshot.dueCards(at: nextDay, calendar: calendar).first)
        #expect(next.revision == original.revision + 1)
        #expect(next.intervalDays == 3)
        let second = try reopenedStore.score(next.attempt, rating: .forgot, at: nextDay, calendar: calendar)
        #expect(second.snapshot.events.map(\.rating) == [.remembered, .forgot])
        #expect(second.event.nextDueDay.day == 20)
        let afterRemove = try reopenedStore.remove(next.id)
        #expect(afterRemove.cards.isEmpty)
        #expect(afterRemove.events == second.snapshot.events)
    }

    @Test
    func batchSourceDeletionPurgesCardsAndEventsEvenAfterQueueRemoval() throws {
        let fixture = try ReviewFixture()
        defer { fixture.cleanup() }
        let history = ReviewSourceKey(kind: .history, id: UUID())
        let material = ReviewMaterial(
            source: fixture.material.source,
            expression: fixture.material.expression,
            originalSentence: fixture.material.originalSentence,
            contexts: [ReviewContext(sentence: "Set aside the filing for today.", sources: [history])]
        )
        let store = ReviewStore(fileURL: fixture.fileURL)
        let card = try #require(store.enqueue(material).cards.first)
        let scored = try store.score(card.attempt, rating: .fluent)
        #expect(scored.event.sourceKeys.contains(history))
        #expect(try store.remove(card.id).events.count == 1)
        let requeued = try store.enqueue(material)
        #expect(requeued.cards.count == 1)
        let anotherSource = ReviewSourceKey(kind: .collection, id: UUID())
        let other = ReviewMaterial(source: anotherSource, expression: "steep", originalSentence: "")
        let combined = try store.enqueue(other)
        #expect(combined.cards.count == 2)
        let purged = try store.purge(sources: [history, anotherSource])
        #expect(purged == .empty)
        #expect(try ReviewStore(fileURL: fixture.fileURL).load() == .empty)
    }

    @Test
    func corruptFilesAreReportedAndNeverReplacedByEnqueue() throws {
        let fixture = try ReviewFixture()
        defer { fixture.cleanup() }
        let malformed = Data("invalid review ledger".utf8)
        try malformed.write(to: fixture.fileURL)
        let store = ReviewStore(fileURL: fixture.fileURL)
        #expect(throws: DecodingError.self) { try store.load() }
        #expect(throws: DecodingError.self) { try store.enqueue(fixture.material) }
        #expect(try Data(contentsOf: fixture.fileURL) == malformed)
    }

    @MainActor
    @Test
    func failedScoreCanRetryWithoutAdvancingTheCardOrPublishingAnEvent() throws {
        let fixture = try ReviewFixture()
        defer { fixture.cleanup() }
        let marker = fixture.fileURL.deletingLastPathComponent().appending(path: "simulate-write-failure")
        let store = ReviewStore(fileURL: fixture.fileURL) { data, fileURL in
            if FileManager.default.fileExists(atPath: marker.path) {
                throw CocoaError(.fileWriteUnknown)
            }
            try data.write(to: fileURL, options: .atomic)
        }
        let date = try reviewDate("2026-08-16T10:00:00Z")
        let calendar = try reviewCalendar("UTC")
        let model = ReviewModel(store: store, now: { date }, calendar: { calendar })
        #expect(model.enqueue(fixture.material))
        model.startSession()
        let card = try #require(model.currentCard)
        #expect(!model.score(.forgot, for: card.attempt))
        model.chooseContext(0)
        #expect(model.selectedContext?.sentence == "Set aside a little for tomorrow.")
        #expect(!model.isRevealed)
        model.reveal()

        try Data().write(to: marker)
        #expect(!model.score(.forgot, for: card.attempt))
        #expect(model.canRetry)
        #expect(model.currentCard == card)
        #expect(model.isRevealed)
        #expect(model.events.isEmpty)
        #expect(try store.load().events.isEmpty)

        try FileManager.default.removeItem(at: marker)
        model.retry()
        #expect(model.phase == .completed)
        #expect(model.events.map(\.rating) == [.forgot])
        #expect(!model.canRetry)
        #expect(!model.score(.fluent, for: card.attempt))
        #expect(try ReviewStore(fileURL: fixture.fileURL).load().events == model.events)
    }

    @MainActor
    @Test
    func shortPracticeEndsWithDueCardsRemainingAndKeepsTheNextGroupAvailable() throws {
        let fixture = try ReviewFixture()
        defer { fixture.cleanup() }
        let date = try reviewDate("2026-08-16T10:00:00Z")
        let calendar = try reviewCalendar("UTC")
        let model = ReviewModel(store: ReviewStore(fileURL: fixture.fileURL), now: { date }, calendar: { calendar })
        for index in 0...ReviewSchedule.sessionLimit {
            #expect(model.enqueue(ReviewMaterial(
                source: ReviewSourceKey(kind: .collection, id: UUID()),
                expression: "Synthetic expression \(index)",
                originalSentence: ""
            )))
        }
        model.startPractice()
        #expect(model.totalInPractice == ReviewSchedule.sessionLimit)
        for _ in 0..<ReviewSchedule.sessionLimit {
            let attempt = try #require(model.currentCard?.attempt)
            model.reveal()
            #expect(model.score(.fluent, for: attempt))
            #expect(!model.isRevealed)
        }
        #expect(model.phase == .completed)
        #expect(model.dueCount == 1)
        model.startPractice()
        #expect(model.phase == .practice)
        #expect(model.totalInPractice == 1)
        model.endPractice()
        #expect(model.phase == .queue)
        #expect(model.events.count == ReviewSchedule.sessionLimit)
        #expect(model.clear())
        #expect(model.cards.isEmpty)
        #expect(model.events.isEmpty)
    }
}

private struct ReviewFixture {
    let fileURL: URL
    let material = ReviewMaterial(
        source: ReviewSourceKey(kind: .collection, id: UUID()),
        expression: "set aside",
        originalSentence: "Let’s set aside some reading time.",
        meaning: "留出，预留",
        contexts: [ReviewContext(sentence: "Set aside a little for tomorrow.")]
    )

    init() throws {
        let directory = FileManager.default.temporaryDirectory.appending(path: "LingoPeek-Review-\(UUID())")
        try FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true)
        fileURL = directory.appending(path: "review.json")
    }

    func cleanup() {
        try? FileManager.default.removeItem(at: fileURL.deletingLastPathComponent())
    }
}

private func reviewDate(_ iso8601: String) throws -> Date {
    try #require(ISO8601DateFormatter().date(from: iso8601))
}

private func reviewCalendar(_ timeZone: String) throws -> Calendar {
    var calendar = Calendar(identifier: .gregorian)
    calendar.timeZone = try #require(TimeZone(identifier: timeZone))
    return calendar
}
