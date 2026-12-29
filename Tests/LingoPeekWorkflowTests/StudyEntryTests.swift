import Foundation
import LingobarCore
import Testing
@testable import LingoPeekApp

@MainActor
struct StudyEntryTests {
    @Test
    func incomingTextKeepsAShortExpressionSeparateFromItsSentence() {
        #expect(StudyEntryDraft(selection: " take a break ").title == "take a break")
        let sentence = StudyEntryDraft(selection: "Time to take a break.")
        #expect(sentence.title.isEmpty)
        #expect(sentence.original == "Time to take a break.")
        #expect(sentence.textForAI == sentence.original)
        var withoutPunctuation = StudyEntryDraft(selection: "We can take a break after lunch")
        withoutPunctuation.note = "休息"
        withoutPunctuation.moveToSentence()
        #expect(withoutPunctuation.title.isEmpty)
        #expect(withoutPunctuation.note == "休息")
        #expect(withoutPunctuation.original == "We can take a break after lunch")
        withoutPunctuation.expression = "take a break"
        withoutPunctuation.moveToSentence()
        #expect(withoutPunctuation.original == "We can take a break after lunch")
        #expect(withoutPunctuation.title == "take a break")
        #expect(StudyEntryDraft(selection: "我们需要休息一下。").phrase.type == "文本")
    }

    @Test
    func manualEntryAndDuplicateSubmissionArePrivateAndIdempotent() throws {
        let folder = FileManager.default.temporaryDirectory.appending(path: UUID().uuidString)
        defer { try? FileManager.default.removeItem(at: folder) }
        let data = LearningSharedData(directory: folder)
        let state = LingobarHubState(learning: data)
        var requests = 0
        state.onLanguageAction = { _, _ in requests += 1 }
        for _ in 0..<2 {
            #expect(state.beginEntry("  take a break  "))
            var draft = try #require(state.entryDraft)
            #expect(!draft.canCollect)
            draft.note = "  休息一下 "
            draft.sentence = "Let's take a break after lunch."
            #expect(state.collect(draft))
            #expect(!state.collect(draft))
        }
        #expect(requests == 0)
        #expect(state.collectionItems.count == 1)
        #expect(state.selectedItem?.title == "take a break")
        #expect(state.selectedItem?.note == "休息一下")
        #expect(state.corpus.entries.first?.encounterCount == 0)
        #expect(state.corpus.entries.first?.contexts.first?.sentence == "Let's take a break after lunch.")
        #expect(try data.lookups.load().isEmpty)
        #expect(try data.history.load().isEmpty)
        #expect(data.review.cards.isEmpty)
    }

    @Test
    func answerLabelsFollowTheSelectedNoteInsteadOfTheWholeCard() throws {
        let folder = FileManager.default.temporaryDirectory.appending(path: UUID().uuidString)
        defer { try? FileManager.default.removeItem(at: folder) }
        let data = LearningSharedData(directory: folder)
        let hub = LingobarHubState(learning: data)
        let lesson = try #require(StarterLesson.examples.first { $0.expression == "set aside" })
        hub.collectStarterPhrase(lesson)
        #expect(hub.beginEntry("set aside"))
        var draft = try #require(hub.entryDraft)
        draft.sentence = "Can we set aside an hour on Friday?"
        draft.note = "可能是留点时间？"
        #expect(hub.collect(draft))
        let hand = try #require(hub.selectedItem)
        let entry = try #require(hub.corpus.entries.first)
        let example = try #require(entry.contexts.first { $0.sentence == lesson.sentence })
        let material = data.material(for: entry, selected: example)
        let alternate = try #require(material.contexts.first { $0.sentence == draft.sentence })
        let collection = hub.collectionItems
        #expect(ReviewPrompt(material: material, context: nil, collection: collection).answerTitle == "本句中的意思")
        #expect(ReviewPrompt(material: material, context: alternate, collection: collection).answerTitle == "我的笔记")
        let fromCollection = data.material(for: hand, in: hub.corpus)
        #expect(ReviewPrompt(material: fromCollection, context: nil, collection: collection).answerTitle == "我的笔记")
        let other = try #require(fromCollection.contexts.first { $0.sentence == lesson.sentence })
        #expect(ReviewPrompt(material: fromCollection, context: other, collection: collection).answerTitle == "本句中的意思")
    }

    @Test
    func sendingUsesOnlyThePromisedFieldAndLeavesRecoverableNotes() throws {
        let folder = FileManager.default.temporaryDirectory.appending(path: UUID().uuidString)
        defer { try? FileManager.default.removeItem(at: folder) }
        let state = LingobarHubState(learning: LearningSharedData(directory: folder))
        state.settings = LingobarSettingsSnapshot(baseURLString: "https://example.invalid/v1", apiToken: "fixture")
        var requests: [String] = []
        state.onLanguageAction = { text, _ in requests.append(text) }
        let longText = "I like to take a break and have a cup of tea after lunch."
        #expect(state.beginEntry(longText))
        var draft = try #require(state.entryDraft)
        #expect(draft.title.isEmpty)
        #expect(draft.original == longText)
        draft.expression = "take a break"
        draft.note = "只供自己查看"
        state.requestAction(.collect, for: draft)
        #expect(requests.isEmpty)
        state.requestAction(.translate, for: draft)
        state.requestAction(.translate, for: draft)
        #expect(requests == ["take a break"])
        #expect(state.retainedDraft == draft)
        #expect(state.entryDraft == nil)
        #expect(!state.beginEntry("replace-draft"))
        #expect(state.beginEntry())
        #expect(state.entryDraft == draft)
        #expect(state.collect(draft))
        #expect(state.retainedDraft == nil)
        #expect(state.selectedItem?.note == "只供自己查看")
        #expect(state.selectedItem?.sourceText == longText)
        #expect(state.beginEntry("read"))
        state.requestAction(.translate, for: try #require(state.entryDraft))
        state.clearLearningData()
        #expect(state.entryDraft == nil)
        #expect(state.retainedDraft == nil)
    }

    @Test
    func lessonBankHasMatchingPromptsAndDistinctContexts() throws {
        let folder = FileManager.default.temporaryDirectory.appending(path: UUID().uuidString)
        defer { try? FileManager.default.removeItem(at: folder) }
        let state = LingobarHubState(learning: LearningSharedData(directory: folder))
        state.chooseLessons(.basics)
        for lesson in StarterLesson.examples {
            #expect(!HighlightedExpression(lesson.sentence, expression: lesson.expression).matches.isEmpty)
            #expect(!lesson.meaning.isEmpty && !lesson.tip.isEmpty && !lesson.translation.isEmpty)
            #expect(StarterLesson.examples[state.starterIndex] == lesson)
            state.collectStarterPhrase(lesson)
        }
        #expect(state.starterIndex == 0)
        #expect(state.collectionItems.count == StarterLesson.examples.count)
        #expect(state.growthDashboard.encounterCount == 0)
        #expect(state.growthDashboard.reviewCount == 0)
        let aside = try #require(state.corpus.entries.first(where: { $0.expression == "set aside" }))
        #expect(aside.contexts.count == 2)
        #expect(aside.contexts.contains { $0.meaning == "留出（时间）" })
        #expect(aside.contexts.contains { $0.meaning == "预留（资金）" })
    }

    @Test
    func correctingANoteKeepsProgressAndDoesNotMergeUnrelatedExpressions() throws {
        let folder = FileManager.default.temporaryDirectory.appending(path: UUID().uuidString)
        defer { try? FileManager.default.removeItem(at: folder) }
        let data = LearningSharedData(directory: folder)
        let hub = LingobarHubState(learning: data)
        #expect(hub.beginEntry("take a break"))
        var draft = try #require(hub.entryDraft)
        draft.note = "休吸"
        #expect(hub.collect(draft))
        let item = try #require(hub.selectedItem)
        #expect(data.review.enqueue(data.material(for: item, in: hub.corpus)))
        hub.startReview()
        let attempt = try #require(data.review.currentCard?.attempt)
        data.review.reveal()
        #expect(data.review.score(.remembered, for: attempt))
        let before = try #require(data.review.cards.first)
        hub.editManualEntry(item)
        var change = try #require(hub.entryDraft)
        #expect(change.fixedExpression)
        change.expression = "break a promise"
        #expect(!hub.collect(change))
        #expect(try data.phrases.load().first?.title == "take a break")
        change.expression = "take a break"
        change.note = "休息一下"
        change.sentence = "Let's take a break after lunch."
        #expect(hub.collect(change))
        let restored = LearningSharedData(directory: folder)
        let corrected = try #require(restored.review.cards.first)
        #expect(corrected.id == before.id)
        #expect(corrected.dueDay == before.dueDay)
        #expect(corrected.intervalDays == before.intervalDays)
        #expect(corrected.material.meaning == change.note)
        #expect(corrected.material.originalSentence == change.sentence)
        #expect(restored.review.events.count == 1)
        #expect(try restored.phrases.load().map(\.id) == [item.id])
    }

    @Test
    func aLaterEncounterAddsALiveSenseWithoutRewritingTheSavedCard() throws {
        let folder = FileManager.default.temporaryDirectory.appending(path: UUID().uuidString)
        defer { try? FileManager.default.removeItem(at: folder) }
        let data = LearningSharedData(directory: folder)
        let hub = LingobarHubState(learning: data)
        hub.collectStarterPhrase()
        let first = try #require(hub.selectedItem)
        #expect(data.review.enqueue(data.material(for: first, in: hub.corpus)))
        let original = data.review.snapshot
        hub.collectStarterPhrase(try #require(StarterLesson.examples.last))
        let second = try #require(hub.selectedItem)
        hub.startReview()
        data.review.nextContext()
        #expect(data.review.selectedContext?.meaning == "预留（资金）")
        #expect(data.review.snapshot == original)
        hub.delete(second)
        #expect(data.review.selectedContext == nil)
        #expect(data.review.currentCard?.material.contexts.isEmpty == true)
        #expect(data.review.snapshot == original)
    }

    @Test
    func protectedFileKeepsItsCardAndScoreOnDeleteAndClear() throws {
        let folder = FileManager.default.temporaryDirectory.appending(path: UUID().uuidString)
        let file = folder.appending(path: "phrases.json")
        defer {
            try? FileManager.default.setAttributes([.immutable: false], ofItemAtPath: file.path)
            try? FileManager.default.removeItem(at: folder)
        }
        let data = LearningSharedData(directory: folder)
        let state = LingobarHubState(learning: data)
        state.collectStarterPhrase()
        let item = try #require(state.selectedItem)
        #expect(data.review.enqueue(data.material(for: item, in: state.corpus)))
        state.startReview()
        let attempt = try #require(data.review.currentCard?.attempt)
        data.review.reveal()
        #expect(data.review.score(.remembered, for: attempt))
        let snapshot = data.review.snapshot
        try FileManager.default.setAttributes([.immutable: true], ofItemAtPath: file.path)
        #expect(throws: (any Error).self) { try data.delete(item) }
        #expect(throws: (any Error).self) { try data.clear() }
        let after = LearningSharedData(directory: folder)
        #expect(try after.phrases.load().map(\.id) == [item.id])
        #expect(after.review.snapshot == snapshot)
        #expect(after.review.events.count == 1)
    }

    @Test
    func correctingAMergedContextKeepsBothSourceMeanings() throws {
        let folder = FileManager.default.temporaryDirectory.appending(path: UUID().uuidString)
        defer { try? FileManager.default.removeItem(at: folder) }
        let data = LearningSharedData(directory: folder)
        let hub = LingobarHubState(learning: data)
        for note in ["银行", "银痕"] {
            #expect(hub.beginEntry("bank"))
            var draft = try #require(hub.entryDraft)
            draft.note = note
            draft.sentence = "I went to the bank."
            #expect(hub.collect(draft))
        }
        let entry = try #require(hub.corpus.entries.first)
        hub.addCorpusToReview(entry, entry.contexts.first)
        let original = try #require(data.review.cards.first)
        #expect(original.material.dependencies.count == 2)
        let typo = try #require(hub.collectionItems.first { $0.note == "银痕" })
        hub.editManualEntry(typo)
        var edit = try #require(hub.entryDraft)
        edit.sentence = "She deposited money at the bank."
        edit.note = "银行（金融机构）"
        #expect(hub.collect(edit))
        let card = try #require(LearningSharedData(directory: folder).review.cards.first)
        #expect(card.id == original.id)
        #expect(card.dueDay == original.dueDay)
        #expect(card.material.originalSentence == edit.sentence)
        #expect(card.material.meaning == edit.note)
        #expect(card.material.contexts.first?.meaning == "银行")
        #expect(card.material.contexts.first?.sentence == "I went to the bank.")
    }

    @Test
    func scheduledOrPausedCardDoesNotStartASeparateDueCard() throws {
        let folder = FileManager.default.temporaryDirectory.appending(path: UUID().uuidString)
        defer { try? FileManager.default.removeItem(at: folder) }
        let data = LearningSharedData(directory: folder)
        let state = LingobarHubState(learning: data)
        for lesson in StarterLesson.examples.prefix(2) {
            state.collectStarterPhrase(lesson)
            let saved = try #require(state.selectedItem)
            #expect(data.review.enqueue(data.material(for: saved, in: state.corpus)))
        }
        let first = try #require(data.review.cards.first)
        #expect(data.review.setPaused(true, for: first.id))
        let paused = try #require(data.review.cards.first { $0.id == first.id })
        #expect(data.review.dueCount == 1)
        state.openQueuedCard(paused)
        #expect(data.review.phase == .queue)
        #expect(data.review.currentCard == nil)
        #expect(data.review.setPaused(false, for: first.id))
        state.openQueuedCard(try #require(data.review.cards.first))
        #expect(data.review.phase == .practice)
        let attempt = try #require(data.review.currentCard?.attempt)
        data.review.reveal()
        #expect(data.review.score(.remembered, for: attempt))
        data.review.endPractice()
        let scheduled = try #require(data.review.cards.first { $0.id == attempt.cardID })
        #expect(data.review.dueCount == 1)
        state.openQueuedCard(scheduled)
        #expect(data.review.phase == .queue)
        #expect(data.review.events.count == 1)
    }

    @Test
    func refreshNoticesAtomicReplacementEvenWithIdenticalTimeAndLength() throws {
        let folder = FileManager.default.temporaryDirectory.appending(path: UUID().uuidString)
        defer { try? FileManager.default.removeItem(at: folder) }
        let data = LearningSharedData(directory: folder)
        let state = LingobarHubState(learning: data)
        let url = folder.appending(path: "phrases.json")
        let time = Date(timeIntervalSince1970: 1_700_000_000)
        var item = SavedPhrase(title: "map", note: "地图", type: "英文")
        for term in ["map", "pen"] {
            item.title = term
            try data.phrases.save([item])
            try FileManager.default.setAttributes([.modificationDate: time], ofItemAtPath: url.path)
            state.refreshLibrary()
            state.refreshLibrary()
            #expect(state.corpus.entries.first?.expression == term)
            #expect(state.growthDashboard.recentSources.first?.text == term)
        }
        try FileManager.default.removeItem(at: url)
        state.refreshLibrary()
        #expect(state.corpus.entries.isEmpty)
        #expect(state.growthDashboard.recentSources.isEmpty)
    }
}
