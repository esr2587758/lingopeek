import Foundation
import LingobarCore
import Testing

struct CorpusTests {
    @Test
    func combinesHistoryAndCollectionWithoutCountingACollectionAsAnotherLookup() throws {
        let reading = record("Maya set aside twenty minutes to read.", meaning: "留出时间", app: "Books", at: 1)
        let budgeting = record("We set aside some money for repairs.", meaning: "留出资金", app: "Notes", at: 2)
        let collected = SavedPhrase(
            title: "ＳＥＴ   Aside",
            note: "留出时间",
            type: "短语",
            sourceText: reading.sourceText,
            sourceAppName: "Books",
            createdAt: date(3)
        )
        let index = CorpusIndex(history: [reading, budgeting], collection: [collected])
        let entry = try #require(index.entries.first)

        #expect(index.entries.count == 1)
        #expect(entry.id == CorpusExpression.id(for: "  Set\tASIDE "))
        #expect(entry.encounterCount == 2)
        #expect(entry.lastEncounteredAt == date(2))
        #expect(entry.isCollected)
        #expect(entry.contexts.count == 2)
        #expect(index.filtered(query: "books", filter: .collected).map(\.id) == [entry.id])
        #expect(index.filtered(query: "留出资金", filter: .withContext).map(\.id) == [entry.id])
        #expect(index.filtered(query: "time", filter: .repeated).isEmpty)
        #expect(index.filtered(query: "minutes", filter: .repeated).map(\.id) == [entry.id])
        #expect(index.repeatHint(for: "set aside") == nil)

        let context = try #require(entry.contexts.first { $0.sourceAppName == "Books" })
        #expect(context.sentence == reading.sourceText)
        #expect(context.meanings == ["留出时间"])
        #expect(Set(context.references) == [.history(reading.id), .collection(collected.id)])
    }

    @Test
    func countsOnlyUniqueLiveEventsAndExcludesTheCurrentQueryFromRecall() throws {
        let record = record("set aside", meaning: "留出", app: "Books", at: 1)
        let previous = CorpusLookup(id: UUID(), historyID: record.id, record: record)
        var reopenedFromAnotherApp = record
        reopenedFromAnotherApp.createdAt = date(2)
        reopenedFromAnotherApp.updatedAt = date(2)
        reopenedFromAnotherApp.sourceAppName = "Notes"
        let current = CorpusLookup(id: UUID(), historyID: record.id, record: reopenedFromAnotherApp)
        let orphan = CorpusLookup(id: UUID(), historyID: UUID(), record: record)
        let index = CorpusIndex(history: [record], collection: [], lookups: [previous, current, previous, orphan])
        let entry = try #require(index.entries.first)

        #expect(index.entries.count == 1)
        #expect(entry.encounterCount == 2)
        #expect(entry.lastEncounteredAt == date(2))
        #expect(Set(entry.contexts.compactMap(\.sourceAppName)) == ["Books", "Notes"])
        #expect(entry.contexts.allSatisfy { $0.sentence == nil })
        #expect(index.repeatHint(for: "SET ASIDE", excluding: current.id)?.previousEncounterCount == 1)
        #expect(index.repeatHint(for: "set aside", excluding: current.id)?.lastEncounteredAt == date(1))
        #expect(index.repeatHint(for: "set") == nil)
        #expect(CorpusIndex(history: [record], collection: [], lookups: [current])
            .repeatHint(for: "set aside", excluding: current.id) == nil)
        #expect(CorpusIndex(history: [], collection: [], lookups: [previous]).entries.isEmpty)
        #expect(try JSONDecoder().decode(CorpusLookup.self, from: JSONEncoder().encode(previous)) == previous)
    }

    @Test
    func keepsOnlyPresentTextAndIgnoresTypedInputAndInventedExamples() throws {
        let source = "The painter finished an article and set aside the sketch."
        let added = LingobarLearningInsights(
            collocations: [
                GrammarCollocation(phrase: "art", pos: "noun", zh: "艺术", note: "", example: "I enjoy art."),
                GrammarCollocation(phrase: "set aside", pos: "verb", zh: "收起", note: "", example: "Set aside some time.")
            ],
            phrases: [GrammarPhrase(en: "made up", zh: "编造")],
            grammarPoints: []
        )
        let item = record(source, meaning: "留出", app: "当前 App", at: 1, insights: added)
        let typed = record("my typed words", expression: "my typed words", meaning: "", app: "输入模式", at: 2)
        let placeholder = SavedPhrase(title: "break even", note: "", type: "短语")
        let generated = SavedPhrase(title: "Please set aside some time", note: "例句", type: "例句")
        let index = CorpusIndex(history: [item, typed], collection: [placeholder, generated])
        let grounded = try #require(index.entries.first { $0.expression == "set aside" })
        let collectedOnly = try #require(index.entries.first { $0.expression == "break even" })

        #expect(index.entries.count == 2)
        #expect(grounded.contexts.map(\.sentence) == [source])
        #expect(grounded.contexts[0].sourceAppName == nil)
        #expect(grounded.contexts[0].meanings == ["留出", "收起"])
        #expect(collectedOnly.contexts[0].sentence == nil)
        #expect(collectedOnly.contexts[0].sourceAppName == nil)
        #expect(collectedOnly.contexts[0].meaning == nil)
        #expect(collectedOnly.encounterCount == 0)
        #expect(collectedOnly.lastEncounteredAt == nil)
        #expect(index.filtered(query: "", filter: .withContext).map(\.id) == [grounded.id])
    }

    @Test
    func groupsAnIdentifiedPhraseInsideAShortSelectionWithoutTreatingTheSelectionAsAnotherExpression() {
        let shortSelection = record("We set aside time", meaning: "留出", app: "Notes", at: 1)
        let index = CorpusIndex(history: [shortSelection], collection: [])

        #expect(index.entries.map(\.expression) == ["set aside"])
        #expect(index.entries.first?.contexts.first?.sentence == shortSelection.sourceText)
    }

    @Test
    func preservesDistinctAccentsAndMergesUnicodeAndApostropheVariants() {
        #expect(CorpusExpression.id(for: "CAFÉ") == CorpusExpression.id(for: "Cafe\u{301}"))
        #expect(CorpusExpression.id(for: "café") != CorpusExpression.id(for: "cafe"))
        #expect(CorpusExpression.id(for: " l’esprit  d’équipe ") == CorpusExpression.id(for: "L'ESPRIT D'ÉQUIPE"))
    }

    @Test
    func keepsLookupsAttachedToExpressionsFromTheirOwnResult() throws {
        var original = record("The workshop may take off before we set aside time.", meaning: "留出", app: "Notes", at: 1)
        let lookup = CorpusLookup(id: UUID(), historyID: original.id, record: original)
        original.resultSnapshot.learningInsights.phrases = [GrammarPhrase(en: "take off", zh: "起飞")]
        original.updatedAt = date(3)
        let index = CorpusIndex(history: [original], collection: [], lookups: [lookup])
        let newPhrase = try #require(index.entries.first { $0.expression == "take off" })

        #expect(newPhrase.encounterCount == 0)
        #expect(newPhrase.lastEncounteredAt == nil)
        #expect(newPhrase.contexts[0].meaning == "起飞")
        #expect(index.repeatHint(for: "take off") == nil)
        #expect(index.repeatHint(for: "set aside")?.lastEncounteredAt == date(1))
    }

    @Test(arguments: [Bool?.none, false, true])
    func onlyLegacyHistoryWithoutEventsContributesAFallbackEncounter(marker: Bool?) throws {
        let snapshot = record("set aside", meaning: "留出", app: "Books", at: 1, usesLearningLookupLedger: marker)
        let index = CorpusIndex(history: [snapshot], collection: [])
        let entry = try #require(index.entries.first)

        #expect(entry.encounterCount == (marker == true ? 0 : 1))
        #expect(entry.lastEncounteredAt == (marker == true ? nil : date(1)))
        #expect(entry.contexts.first?.meaning == "留出")
        #expect(index.repeatHint(for: "set aside") == nil)
    }

    @Test
    func reopeningOnlyACachedSnapshotKeepsTheContextWithoutRecordingAnEncounter() throws {
        let directory = FileManager.default.temporaryDirectory.appending(path: UUID().uuidString)
        defer { try? FileManager.default.removeItem(at: directory) }
        let store = LingobarHistoryStore(fileURL: directory.appending(path: "history.json"))
        let selection = "We set aside some time to read."
        let cached = record(selection, meaning: "留出", app: "Books", at: 1, action: .grammar, usesLearningLookupLedger: true)
        let reopened = record(selection, meaning: "留出", app: "Books", at: 2, action: .grammar, usesLearningLookupLedger: true)
        try store.append(cached)
        try store.append(reopened)
        let persisted = try store.load()
        let index = CorpusIndex(history: persisted, collection: [])
        let entry = try #require(index.entries.first)

        #expect(persisted.count == 1)
        #expect(persisted.first?.usesLearningLookupLedger == true)
        #expect(entry.encounterCount == 0)
        #expect(entry.lastEncounteredAt == nil)
        #expect(entry.contexts.first?.sentence == selection)
        #expect(index.repeatHint(for: "set aside") == nil)
    }

    @Test
    func countsARealEventInsteadOfItsLegacyFallbackWhenOldAndNewHistoryCoexist() throws {
        let legacyOnly = record("They set aside some money for repairs.", meaning: "留出", app: "Notes", at: 1)
        let legacyWithEvent = record("Maya set aside twenty minutes to read.", meaning: "留出", app: "Books", at: 2)
        let unrecorded = record(
            "Please set aside some time to read.",
            meaning: "留出",
            app: "Safari",
            at: 4,
            usesLearningLookupLedger: true
        )
        var completed = legacyWithEvent
        completed.createdAt = date(3)
        let event = CorpusLookup(id: UUID(), historyID: legacyWithEvent.id, record: completed)
        let index = CorpusIndex(history: [legacyOnly, legacyWithEvent, unrecorded], collection: [], lookups: [event, event])
        let entry = try #require(index.entries.first)

        #expect(entry.contexts.count == 3)
        #expect(entry.encounterCount == 2)
        #expect(entry.lastEncounteredAt == date(3))
        #expect(index.repeatHint(for: "set aside")?.previousEncounterCount == 1)
        #expect(index.repeatHint(for: "set aside", excluding: event.id) == nil)
    }

    @Test(arguments: [("英文", "steep"), ("短语", "break even")])
    func keepsOldEnglishAndPhraseCollectionsWithoutInventingASentence(type: String, title: String) throws {
        let encoded = try JSONSerialization.data(withJSONObject: [
            "title": title,
            "type": type,
            "note": "已有释义"
        ])
        let oldCollection = try JSONDecoder().decode(SavedPhrase.self, from: encoded)
        let index = CorpusIndex(history: [], collection: [oldCollection])
        let entry = try #require(index.entries.first)
        let context = try #require(entry.contexts.first)

        #expect(entry.expression == title)
        #expect(entry.isCollected)
        #expect(entry.encounterCount == 0)
        #expect(context.meaning == "已有释义")
        #expect(context.sentence == nil)
        #expect(context.references == [.collection(oldCollection.id)])
        #expect(index.filtered(query: title, filter: .withContext).isEmpty)
    }

    private func record(
        _ text: String,
        expression: String = "set aside",
        meaning: String,
        app: String,
        at seconds: TimeInterval,
        insights: LingobarLearningInsights = .empty,
        action: LanguageAction = .translate,
        usesLearningLookupLedger: Bool? = nil
    ) -> LingobarHistoryRecord {
        let result = LingobarResult(
            title: "翻译",
            shortcut: "",
            summary: meaning,
            rows: [],
            sideTitle: "",
            chips: [],
            defaultCollectionItem: DefaultCollectionItem(title: expression, note: meaning, type: "短语"),
            learningInsights: insights
        )
        return LingobarHistoryRecord(
            action: action,
            itemType: "短语",
            visibleText: expression,
            copyText: expression,
            note: meaning,
            sourceText: text,
            sourceAppName: app,
            resultSnapshot: result,
            createdAt: date(seconds),
            usesLearningLookupLedger: usesLearningLookupLedger
        )
    }

    private func date(_ seconds: TimeInterval) -> Date {
        Date(timeIntervalSince1970: seconds)
    }
}
