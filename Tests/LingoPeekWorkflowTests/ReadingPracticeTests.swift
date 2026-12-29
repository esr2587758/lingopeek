import Foundation
import LingobarCore
import Testing
@testable import LingoPeekApp

@MainActor
struct ReadingPracticeTests {
    @Test
    func familiarExpressionsWorkAcrossEverydayAndWorkContexts() {
        for (original, form) in [
            ("get rid of", "gotten rid of"), ("get in touch with", "got in touch with"),
            ("come in handy", "came in handy"), ("go wrong", "went wrong"),
            ("keep in mind", "kept in mind"), ("take over", "took it over"),
            ("take advantage of", "taking advantage of"), ("put up with", "putting up with"),
            ("make up for", "made up for"), ("make sense", "makes sense"),
            ("catch up with", "caught up with"), ("fall through", "fell through"),
            ("lead to", "led to"), ("deal with", "dealt with"), ("follow up on", "followed up on"),
            ("rely on", "relied on"), ("carry out", "carried it out"), ("rule out", "ruled them out"),
            ("break down", "broke it down"), ("sort out", "sorted it out"),
            ("leave out", "left it out"), ("push back", "pushed it back"), ("give up", "gave it up")
        ] {
            #expect(CorpusExpression.id(for: original) == CorpusExpression.id(for: form))
            #expect(!ExpressionMatcher.ranges(in: form, expression: original).isEmpty)
            #expect(ExpressionMatcher.ranges(in: "x" + form, expression: original).isEmpty)
        }
    }

    @Test
    func everyLessonHasAUsefulCueAndSecondContext() throws {
        let folder = FileManager.default.temporaryDirectory.appending(path: UUID().uuidString)
        defer { try? FileManager.default.removeItem(at: folder) }
        let data = LearningSharedData(directory: folder)
        let state = LingobarHubState(learning: data)
        #expect(state.lessonTrack == .everyday)
        for track in StarterLesson.Track.allCases {
            state.chooseLessons(track)
            for lesson in track.lessons {
                #expect(state.currentLesson == lesson)
                if track != .basics {
                    let exercise = try #require(lesson.practice)
                    #expect(!exercise.answer.isEmpty && !exercise.question.isEmpty)
                    #expect(exercise.example != lesson.sentence)
                    #expect(!ExpressionMatcher.ranges(in: exercise.example, expression: lesson.expression).isEmpty)
                    #expect((exercise.core != nil) == (track == .sentences))
                }
                state.collectStarterPhrase(lesson)
                let item = try #require(state.selectedItem)
                let material = data.material(for: item, in: state.corpus)
                let prompt = ReviewPrompt(material: material, context: nil)
                #expect(prompt.kind == .inContext)
                #expect(RecallStyle.available(for: prompt).contains(.gap))
                #expect(state.corpus.entries.contains { $0.id == CorpusExpression.id(for: lesson.expression) })
            }
        }
        #expect(data.review.cards.isEmpty)
        #expect(try data.lookups.load().isEmpty && data.history.load().isEmpty)
    }

    @Test
    func bothCollectionOrdersAttachTheOtherSentenceWithoutLosingTheAttempt() throws {
        for inverse in [true, false] {
            let folder = FileManager.default.temporaryDirectory.appending(path: UUID().uuidString)
            defer { try? FileManager.default.removeItem(at: folder) }
            let data = LearningSharedData(directory: folder)
            let state = LingobarHubState(learning: data)
            var phrases = [
                SavedPhrase(title: "ended up", note: "结果却", type: "短语", sourceText: "We ended up waiting for hours."),
                SavedPhrase(title: "end up", note: "最终", type: "短语", sourceText: "Where did you end up?")
            ]
            if inverse { phrases.reverse() }
            try data.phrases.save([phrases[0]])
            state.refreshLibrary()
            let first = try #require(state.collectionItems.first)
            #expect(data.review.enqueue(data.material(for: first, in: state.corpus)))
            let original = data.review.snapshot
            try data.phrases.save(phrases)
            state.refreshLibrary()
            let entry = try #require(state.corpus.entries.first)
            #expect(entry.expression == "end up")
            #expect(entry.contexts.count == 2)
            #expect(state.corpus.entries.count == 1)
            #expect(state.corpus.filtered(query: "ending up", filter: .all).count == 1)
            let second = try #require(state.collectionItems.first { $0.id == phrases[1].id })
            #expect(data.review.enqueue(data.material(for: second, in: state.corpus)))
            #expect(data.review.snapshot == original)
            state.startReview()
            data.review.nextContext()
            let card = try #require(data.review.currentCard)
            let alternate = ReviewPrompt(material: card.material, context: data.review.selectedContext)
            #expect(alternate.kind == .inContext)
            #expect(alternate.sentence == phrases[1].sourceText)
            #expect(alternate.meaning == phrases[1].note)
            data.review.reveal()
            #expect(data.review.score(.remembered, for: card.attempt))
            let restored = LearningSharedData(directory: folder)
            #expect(restored.review.cards.count == 1 && restored.review.events.count == 1)
        }
    }

    @Test
    func oldSnapshotWithTwoFormNamesCountsOnlyOneEncounter() throws {
        let full = "The update ended up making the problem worse."
        let result = LingobarResult(
            title: "翻译", shortcut: "", summary: "更新让问题更严重了。", rows: [], sideTitle: "", chips: [],
            defaultCollectionItem: .init(title: "ended up", note: "结果却", type: "短语"),
            learningInsights: .init(collocations: [], phrases: [.init(en: "end up", zh: "最终")], grammarPoints: [])
        )
        let record = try #require(LingobarHistoryRecord.make(
            action: .translate, sourceText: full, sourceAppName: "Fixture", result: result
        ))
        let lookup = CorpusLookup(id: UUID(), historyID: record.id, record: record)
        let index = CorpusIndex(history: [record], collection: [], lookups: [lookup])
        #expect(lookup.expressionIDs.count == 1)
        #expect(index.entries.count == 1)
        #expect(index.entries.first?.encounterCount == 1)
        #expect(index.repeatHint(for: "ending up")?.previousEncounterCount == 1)
    }

    @Test
    func distinctReviewKeepsOnlyTheLatestSelfRatingForEachExpression() {
        let now = Date()
        func score(_ key: String, _ offset: TimeInterval, _ rating: GrowthEvent.SelfRating) -> GrowthEvent {
            .init(id: UUID(), occurredAt: now.addingTimeInterval(offset),
                  activity: .review(cardID: UUID(), sourceID: nil, rating: rating, isCorrect: nil),
                  expressionKey: key)
        }
        let dashboard = GrowthDashboard(dueCount: 0, events: [
            score("counting on", -5, .forgot), score("count on", -60, .remembered),
            score("put it off", -1, .fluent), score("get around to", -900000, .remembered)
        ], sources: [], now: now)
        #expect(dashboard.reviewCount == 3)
        #expect(dashboard.selfRecall.successes == 2)
        #expect(dashboard.distinctRecall.total == 2)
        #expect(dashboard.distinctRecall.successes == 1)
    }

    @Test
    func cueNeverShowsTheAnswerInEnglishOrStripsTheLearnersPronoun() {
        let material = ReviewMaterial(
            source: .init(kind: .collection, id: UUID()), expression: "put off",
            originalSentence: "Can we put it off?", meaning: "推迟"
        )
        let prompt = ReviewPrompt(material: material, context: nil)
        #expect(String(RecallStyle.gap.cue(for: prompt).characters) == "Can we ____ it ____?")
        #expect(String(RecallStyle.produce.cue(for: prompt).characters) == "推迟")
        let leaky = ReviewPrompt(material: material, context: .init(sentence: "We put it off.", meaning: "推迟，put off"))
        #expect(!RecallStyle.available(for: leaky).contains(.produce))
    }
}
