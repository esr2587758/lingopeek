import Foundation
import Testing
@testable import LingobarCore
@testable import LingoPeekApp

struct ReviewTests {
    @Test
    func recallAndAnswerUseOnlyTheChosenSentenceAndMeaning() {
        let material = ReviewMaterial(
            source: .init(kind: .collection, id: UUID()),
            expression: "set aside",
            originalSentence: "We set aside some money for repairs.",
            meaning: "留出资金",
            contexts: [
                ReviewContext(sentence: "Maya set aside twenty minutes to read.", meaning: "留出时间"),
                ReviewContext(sentence: "Set aside the blue folder.")
            ]
        )
        let original = ReviewPrompt(material: material, context: nil)
        #expect(String(original.cue.characters) == material.originalSentence)
        #expect(original.meaning == "留出资金")

        let reading = ReviewPrompt(material: material, context: material.contexts[0])
        #expect(String(reading.cue.characters) == material.contexts[0].sentence)
        #expect(!String(reading.cue.characters).contains("留出"))
        #expect(reading.meaning == "留出时间")

        let withoutMeaning = ReviewPrompt(material: material, context: material.contexts[1])
        #expect(String(withoutMeaning.cue.characters) == "____ the blue folder.")
        #expect(withoutMeaning.spellingHint == "提示 · 2 个词，首字母是 s、a")
        #expect(withoutMeaning.meaning.isEmpty)
        #expect(withoutMeaning.sentence == "Set aside the blue folder.")
    }

    @Test
    func standaloneWordsAndBilingualSourcesNeverExposeTheStoredAnswer() {
        let source = ReviewSourceKey(kind: .corpus, id: UUID())
        for sentence in ["", "Lantern", "A lantern is a 灯笼.", "灯笼"] {
            let material = ReviewMaterial(
                source: source, expression: "lantern", originalSentence: sentence, meaning: "灯笼"
            )
            let card = ReviewPrompt(material: material, context: nil)
            #expect(String(card.cue.characters) == "lantern")
            #expect(card.meaning == "灯笼")
            #expect(card.kind == .meaning)
        }
        let empty = ReviewPrompt(
            material: ReviewMaterial(source: source, expression: "steep", originalSentence: ""),
            context: nil
        )
        #expect(String(empty.cue.characters) == "steep")
        #expect(empty.kind == .selfPractice)
        #expect(empty.meaning.isEmpty)
        #expect(empty.spellingHint == nil)
    }

    @Test
    func longSelectionsKeepTheRelevantSentenceAndPreserveTheFullSource() {
        let target = "Maya set aside twenty minutes to read."
        let padding = String(repeating: "We went through the notes. ", count: 14)
        let sentence = padding + target + " " + padding
        let prompt = ReviewPrompt(
            material: ReviewMaterial(
                source: .init(kind: .corpus, id: UUID()), expression: "set aside",
                originalSentence: sentence, meaning: "留出时间"
            ),
            context: nil
        )
        #expect(prompt.isExcerpt)
        #expect(String(prompt.cue.characters) == target)
        #expect(prompt.sentence == sentence.trimmingCharacters(in: .whitespacesAndNewlines))
    }

    @Test
    func collectionLabelsStayInTheLibraryButAreNotDefinitions() throws {
        for label in ["来自原文", "主改写", "追问回答", "例句 12"] {
            let saved = SavedPhrase(title: "set aside", note: label, type: "短语")
            let item = try #require(LingobarHubLibrary.collectionItems(from: [saved]).first)
            let entry = try #require(CorpusIndex(history: [], collection: [saved]).entries.first)
            #expect(item.note == label)
            #expect(entry.contexts.first?.meaning == nil)
            #expect(ReviewMaterial(collectionItem: item).meaning.isEmpty)
            let legacy = ReviewMaterial(
                source: .init(kind: .collection, id: item.id), expression: item.title,
                originalSentence: "We set aside ten minutes.", meaning: label
            )
            #expect(ReviewPrompt(material: legacy, context: nil).kind == .fillGap)
            #expect(legacy.meaning == label)
        }
        for note in ["来自原文的一条笔记", "例句 12 说明的是预算", "正式", "留出资金"] {
            #expect(CorpusExpression.studyMeaning(note, for: "set aside") == note)
        }
    }

    @Test
    func blanksMatchCompleteExpressionsIncludingSmartQuotes() {
        let phrase = HighlightedExpression("I can’t  wait! I CAN'T WAIT.", expression: "can't wait")
        #expect(phrase.withBlanks == "I ____! I ____.")
        #expect(phrase.matches.count == 2)
        let word = HighlightedExpression("Art isn't part of art-house films.", expression: "art")
        #expect(word.withBlanks == "____ isn't part of art-house films.")
        let literal = HighlightedExpression("I write C++.", expression: "C++")
        #expect(literal.withBlanks == "I write ____.")
    }

    @Test
    func ratingPreviewsMatchTheScheduleOnNewAndPreviouslyReviewedCards() throws {
        let fixture = try ReviewFixture()
        defer { fixture.cleanup() }
        let store = ReviewStore(fileURL: fixture.fileURL)
        let calendar = try reviewCalendar("UTC")
        var date = try reviewDate("2026-12-28T23:59:59Z")
        var card = try #require(store.enqueue(fixture.material, at: date, calendar: calendar).cards.first)
        #expect(ReviewRating.allCases.map(card.nextReviewLabel) == ["明天", "2 天后", "3 天后", "7 天后"])
        for rating in [ReviewRating.fluent, .remembered, .vague, .forgot] {
            let preview = card.nextReviewLabel(for: rating)
            let result = try store.score(card.attempt, rating: rating, at: date, calendar: calendar)
            card = try #require(result.snapshot.cards.first)
            let expected = card.intervalDays == 1 ? "明天" : "\(card.intervalDays) 天后"
            #expect(preview == expected)
            #expect(card.dueDay == ReviewSchedule.dueDay(after: date, intervalDays: card.intervalDays, calendar: calendar))
            date = try #require(card.dueDay.date(in: calendar))
        }
    }

    @MainActor
    @Test
    func contextResetsOnNextCardAndStaleActionsCannotRateIt() throws {
        let fixture = try ReviewFixture()
        defer { fixture.cleanup() }
        let store = ReviewStore(fileURL: fixture.fileURL)
        let calendar = try reviewCalendar("UTC")
        let now = try reviewDate("2026-12-28T23:15:00Z")
        let model = ReviewModel(store: store, now: { now }, calendar: { calendar })
        let original = try #require(store.enqueue(fixture.material, at: now.addingTimeInterval(-1), calendar: calendar).cards.first)
        let second = ReviewMaterial(source: .init(kind: .collection, id: UUID()), expression: "lantern", originalSentence: "", meaning: "灯笼")
        #expect(model.enqueue(second))
        model.startSession()
        #expect(model.contextPosition == 1)
        model.nextContext()
        #expect(model.contextPosition == 2)
        model.nextContext()
        #expect(model.selectedContext == nil)
        model.nextContext()
        model.reveal()
        model.nextContext()
        #expect(model.contextPosition == 2)
        #expect(model.score(.remembered, for: original.attempt))
        #expect(!model.isRevealed)
        #expect(model.contextIndex == nil)
        let next = try #require(model.currentCard)
        #expect(next.material == second)
        #expect(!model.score(.forgot, for: next.attempt))
        model.reveal()
        #expect(!model.score(.forgot, for: original.attempt))
        #expect(model.score(.fluent, for: next.attempt))
        #expect(model.events.map(\.rating) == [.remembered, .fluent])
        #expect(model.nextDueDay == model.events.first?.nextDueDay)
        #expect(model.setPaused(true, for: original.id))
        #expect(model.nextDueDay == model.events.last?.nextDueDay)
        #expect(model.setPaused(true, for: next.id))
        #expect(model.nextDueDay == nil)
    }

    @MainActor
    @Test
    func travellingBackOneDayRemovesANotYetDueCardFromPractice() throws {
        let fixture = try ReviewFixture()
        defer { fixture.cleanup() }
        let store = ReviewStore(fileURL: fixture.fileURL)
        let now = try reviewDate("2026-12-28T23:15:00Z")
        var calendar = try reviewCalendar("Asia/Singapore")
        let model = ReviewModel(store: store, now: { now }, calendar: { calendar })
        #expect(model.enqueue(fixture.material))
        model.startSession()
        let card = try #require(model.currentCard)
        model.reveal()
        calendar = try reviewCalendar("America/Los_Angeles")
        #expect(model.reload())
        #expect(model.phase == .queue)
        #expect(model.dueCount == 0)
        #expect(!model.score(.fluent, for: card.attempt))
        #expect(model.events.isEmpty)
    }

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
