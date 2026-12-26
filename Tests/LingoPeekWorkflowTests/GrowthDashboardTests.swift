import Foundation
import LingobarCore
import Testing
import XCTest

struct GrowthDashboardTests {
    @Test
    func emptyDashboardDoesNotInventActivityOrResults() {
        let dashboard = GrowthDashboard(dueCount: 0, events: [], sources: [], now: Self.now, calendar: Self.calendar)

        #expect(dashboard.dueCount == 0)
        #expect(dashboard.days.count == 7)
        #expect(dashboard.days.allSatisfy { $0.encounters == 0 && $0.reviews == 0 })
        #expect(dashboard.encounterCount == 0)
        #expect(dashboard.reviewCount == 0)
        #expect(dashboard.selfRecall.fraction == nil)
        #expect(dashboard.objectiveAccuracy.fraction == nil)
        #expect(dashboard.repeatedlyForgotten.isEmpty)
        #expect(dashboard.recentSources.isEmpty)
    }

    @Test
    func sevenLocalDaysIncludeMidnightAndTodayButExcludeEarlierAndFutureEvents() throws {
        let calendar = Self.calendar
        let date = try #require(calendar.date(from: DateComponents(year: 2026, month: 3, day: 10, hour: 12)))
        let today = calendar.startOfDay(for: date)
        let firstDay = try #require(calendar.date(byAdding: .day, value: -6, to: today))
        let atStart = GrowthEvent(id: UUID(), occurredAt: firstDay, activity: .encounter(sourceID: nil))
        let atNow = GrowthEvent(id: UUID(), occurredAt: date, activity: .encounter(sourceID: nil))
        let before = GrowthEvent(id: UUID(), occurredAt: firstDay - 1, activity: .encounter(sourceID: nil))
        let future = GrowthEvent(id: UUID(), occurredAt: date + 1, activity: .encounter(sourceID: nil))

        let dashboard = GrowthDashboard(
            dueCount: 4,
            events: [atNow, before, atStart, future, atNow],
            sources: [],
            now: date,
            calendar: calendar
        )

        #expect(dashboard.dueCount == 4)
        #expect(dashboard.days.map(\.encounters) == [1, 0, 0, 0, 0, 0, 1])
        #expect(dashboard.encounterCount == 2)
        #expect(dashboard.days.first?.id == firstDay)
        #expect(dashboard.days.last?.id == today)
        #expect(dashboard.days[5].id.timeIntervalSince(dashboard.days[4].id) == 23 * 3600)
    }

    @Test
    func selfRatingsAndObjectiveAnswersHaveIndependentDenominators() {
        let ratings: [GrowthEvent.SelfRating?] = [.forgot, .unsure, .remembered, .fluent, nil]
        let objective: [Bool?] = [nil, nil, true, nil, false]
        let card = UUID()
        let events = zip(ratings, objective).map { rating, isCorrect in
            GrowthEvent(
                id: UUID(),
                occurredAt: Self.now,
                activity: .review(cardID: card, sourceID: nil, rating: rating, isCorrect: isCorrect)
            )
        }
        let dashboard = GrowthDashboard(dueCount: 0, events: events, sources: [], now: Self.now, calendar: Self.calendar)

        #expect(dashboard.reviewCount == 5)
        #expect(dashboard.days.last?.reviews == 5)
        #expect(dashboard.selfRecall.successes == 2)
        #expect(dashboard.selfRecall.total == 4)
        #expect(dashboard.selfRecall.fraction == 0.5)
        #expect(dashboard.objectiveAccuracy.successes == 1)
        #expect(dashboard.objectiveAccuracy.total == 2)
        #expect(dashboard.objectiveAccuracy.fraction == 0.5)

        let selfRatingOnly = GrowthDashboard(
            dueCount: 0, events: Array(events.prefix(2)), sources: [], now: Self.now, calendar: Self.calendar
        )
        #expect(selfRatingOnly.selfRecall.fraction == 0)
        #expect(selfRatingOnly.objectiveAccuracy.fraction == nil)
    }

    @Test
    func repeatedForgettingUsesDistinctExplicitRatingsAndAvailableSources() {
        let source = Self.source("out of the woods")
        let other = Self.source("at a glance", kind: .collection)
        let missing = Self.source("take stock")
        let mainCard = UUID()
        let singleMiss = UUID()
        let missingCard = UUID()
        func review(_ cardID: UUID, _ sourceID: GrowthSource.ID, _ rating: GrowthEvent.SelfRating, _ date: Date) -> GrowthEvent {
            GrowthEvent(id: UUID(), occurredAt: date, activity: .review(
                cardID: cardID, sourceID: sourceID, rating: rating, isCorrect: nil
            ))
        }
        let old = review(mainCard, source.id, .forgot, Self.now - 12 * 86400)
        let recent = review(mainCard, source.id, .forgot, Self.now - 86_400)
        let single = review(singleMiss, other.id, .forgot, Self.now)
        let events = [
            recent, old, recent, single, single,
            review(singleMiss, other.id, .unsure, Self.now),
            review(missingCard, missing.id, .forgot, Self.now),
            review(missingCard, missing.id, .forgot, Self.now),
            review(mainCard, source.id, .forgot, Self.now + 1)
        ]
        let dashboard = GrowthDashboard(
            dueCount: 0, events: events, sources: [source, other], now: Self.now, calendar: Self.calendar
        )

        #expect(dashboard.repeatedlyForgotten.map(\.id) == [mainCard])
        #expect(dashboard.repeatedlyForgotten.map(\.source) == [source])
        #expect(dashboard.repeatedlyForgotten.map(\.count) == [2])
        #expect(dashboard.repeatedlyForgotten.map(\.lastForgotAt) == [recent.occurredAt])
        #expect(dashboard.reviewCount == 5)
    }

    @Test
    func existingCorpusAndCollectionCanBeOpenedWithoutInflatingEncounters() {
        let old = Self.source("old context", lastSeenAt: Self.now - 60)
        let lookedUp = Self.source("new context", lastSeenAt: Self.now - 180)
        let collection = Self.source("saved phrase", kind: .collection)
        let noLongerAvailable = Self.source("deleted context")
        let events = [
            GrowthEvent(id: UUID(), occurredAt: Self.now - 30, activity: .encounter(sourceID: lookedUp.id)),
            GrowthEvent(id: UUID(), occurredAt: Self.now - 10, activity: .encounter(sourceID: nil)),
            GrowthEvent(id: UUID(), occurredAt: Self.now, activity: .encounter(sourceID: noLongerAvailable.id))
        ]
        let dashboard = GrowthDashboard(
            dueCount: 0, events: events, sources: [collection, lookedUp, old], now: Self.now, calendar: Self.calendar
        )

        #expect(dashboard.encounterCount == 3)
        #expect(dashboard.recentSources == [lookedUp, old, collection])
        let retainedOnly = GrowthDashboard(dueCount: 0, events: [], sources: [old], now: Self.now, calendar: Self.calendar)
        #expect(retainedOnly.encounterCount == 0)
        #expect(retainedOnly.recentSources == [old])
    }

    private static let calendar: Calendar = {
        var calendar = Calendar(identifier: .gregorian)
        calendar.timeZone = TimeZone(identifier: "America/New_York")!
        return calendar
    }()

    private static let now = Date(timeIntervalSince1970: 1_798_219_200)

    private static func source(
        _ text: String,
        kind: GrowthSource.Kind = .corpus,
        lastSeenAt: Date? = nil
    ) -> GrowthSource {
        GrowthSource(id: .init(kind: kind, recordID: UUID()), text: text, lastSeenAt: lastSeenAt)
    }
}

final class GrowthDashboardPerformanceTests: XCTestCase {
    func testWeekProjectionWithRetainedReviewEvents() {
        let now = Date(timeIntervalSince1970: 1_798_219_200)
        let sources = (0..<250).map { index in
            GrowthSource(id: .init(kind: .corpus, recordID: UUID()), text: "Fixture \(index)")
        }
        let events = (0..<12_000).map { index in
            let source = sources[index % sources.count]
            return GrowthEvent(
                id: UUID(),
                occurredAt: now - TimeInterval(index * 600),
                activity: .review(cardID: source.id.recordID, sourceID: source.id, rating: .forgot, isCorrect: nil)
            )
        }

        measure(metrics: [XCTClockMetric(), XCTMemoryMetric()]) {
            let dashboard = GrowthDashboard(dueCount: 20, events: events, sources: sources, now: now)
            XCTAssertEqual(dashboard.repeatedlyForgotten.count, 250)
            XCTAssertEqual(dashboard.days.count, 7)
        }
    }
}
