import Foundation
import LingobarCore
import Testing
@testable import LingoPeekApp

@MainActor
struct LearningSharedWorkflowTests {
    @Test
    func offlinePreviewReturnsDecodableTranslation() async throws {
        let response = try await makePreviewClient().complete(system: "Translate", user: "steep")
        let result = try JSONDecoder().decode(StructuredLingobarResult.self, from: Data(response.utf8))
        #expect(result.rows.map(\.label) == ["释义", "词性"])
    }

    @Test
    func offlinePreviewSupportsAnchoredAndFreeFollowUps() async throws {
        let directory = FileManager.default.temporaryDirectory.appending(path: UUID().uuidString)
        defer { try? FileManager.default.removeItem(at: directory) }
        let data = LearningSharedData(directory: directory)
        let model = makeViewModel(data)
        model.present(selection: "steep", sourceAppName: "Fixture", requestedActionID: "translate")
        try await waitForResult(model)
        model.toggleFollowUpPane()

        func ask(_ question: String) async throws -> String {
            model.submitFollowUp(question)
            for _ in 0..<100 {
                if !model.isFollowUpLoading { break }
                try await Task.sleep(for: .milliseconds(20))
            }
            let exchange = try #require(model.followUpThread.last)
            try #require(exchange.isSuccessful)
            return exchange.answer
        }

        #expect(try await ask("这里的关键词怎么用？").contains("steep"))
        model.toggleFollowUpContextAnchor()
        #expect(try await ask("What does set aside mean?").contains("set aside"))
        #expect(try await ask("What does lantern mean?").contains("lantern"))
        #expect(try await ask("Another word?").contains("离线"))
        #expect(try data.history.load().count == 1)
    }

    @Test
    func sameExpressionOpensEachSourceWithoutAddingEncounters() async throws {
        let directory = FileManager.default.temporaryDirectory.appending(path: UUID().uuidString)
        defer { try? FileManager.default.removeItem(at: directory) }
        let data = LearningSharedData(directory: directory)
        let model = makeViewModel(data)
        model.present(selection: "steep", sourceAppName: "Fixture", requestedActionID: "translate")
        try await waitForResult(model)
        let savedID = try #require(model.saveCurrentPhrase())
        let historyID = try #require(data.history.load().first?.id)
        let hub = LingobarHubState(learning: LearningSharedData(directory: directory))
        let sources = hub.growthDashboard.recentSources.filter { $0.text == "steep" }
        let collection = try #require(sources.first { $0.id.kind == .collection })
        let history = try #require(sources.first { $0.id.kind == .history })
        let corpus = try #require(sources.first { $0.id.kind == .corpus })
        #expect(sources.count == 3)
        #expect(hub.growthDashboard.encounterCount == 1)

        hub.collectionQuery = "unmatched"
        hub.selectedCollectionID = nil
        hub.selectedHistoryID = nil
        hub.openGrowthSource(collection)
        #expect(hub.selectedSection == .collection)
        #expect(hub.selectedCollectionID == savedID)
        #expect(hub.selectedItem?.id == savedID)
        hub.openGrowthSource(history)
        #expect(hub.selectedSection == .history)
        #expect(hub.selectedHistoryID == historyID)
        hub.openGrowthSource(corpus)
        #expect(hub.selectedSection == .corpus)
        #expect(hub.selectedCorpusID == CorpusExpression.id(for: "steep"))
        #expect(hub.growthDashboard.encounterCount == 1)
        #expect(hub.growthDashboard.reviewCount == 0)

        hub.delete(try #require(hub.collectionItems.first { $0.id == savedID }))
        let restarted = LingobarHubState(learning: LearningSharedData(directory: directory))
        #expect(Set(restarted.growthDashboard.recentSources.map(\.id)) == [history.id, corpus.id])
        #expect(restarted.growthDashboard.encounterCount == 1)
        restarted.delete(try #require(restarted.historyItems.first { $0.id == historyID }))
        let empty = LingobarHubState(learning: LearningSharedData(directory: directory))
        #expect(empty.growthDashboard.recentSources.isEmpty)
        #expect(empty.growthDashboard.encounterCount == 0)
    }

    @Test
    func selectionThroughReviewAndRestartThenDeletion() async throws {
        let directory = FileManager.default.temporaryDirectory.appending(path: UUID().uuidString)
        defer { try? FileManager.default.removeItem(at: directory) }
        let data = LearningSharedData(directory: directory)
        let hub = LingobarHubState(learning: data)
        let model = makeViewModel(data)
        let translate = LingobarActionDescriptor(builtInAction: .translate)
        let first = LearningSharedPreview.examples[0]
        let second = LearningSharedPreview.examples[1]
        try LearningSharedScreenshots.hub("01-home-empty.png", state: hub)

        model.presentSelectionLauncher(selection: first, sourceAppName: "Fixture One")
        #expect(try data.lookups.load().isEmpty)
        model.openFromLauncher(translate)
        try await waitForResult(model)
        #expect(model.learningRepeatHint == nil)
        try LearningSharedScreenshots.result("02-first-lookup.png", model: model)
        let firstHistory = try #require(data.history.load().first)
        let firstSnapshot = try #require(firstHistory.storedSnapshot(for: "translate"))
        model.presentSnapshot(
            sourceText: firstHistory.sourceText,
            sourceAppName: firstHistory.sourceAppName,
            sourceAction: .translate,
            resultSnapshot: firstSnapshot.result
        )
        model.perform(translate)
        #expect(try data.lookups.load().count == 1)
        #expect(model.learningRepeatHint == nil)

        model.present(selection: second, sourceAppName: "Fixture Two", requestedActionID: "translate")
        try await waitForResult(model)
        #expect(model.learningRepeatHint?.previousEncounterCount == 1)
        try LearningSharedScreenshots.result("03-repeat-lookup.png", model: model)
        if LearningSharedScreenshots.isEnabled {
            try LearningSharedScreenshots.clickResult(CGPoint(x: 671, y: 160), model: model, onOpenCorpus: hub.showCorpus)
            #expect(hub.selectedSection == .corpus)
            #expect(hub.selectedCorpusID == model.learningRepeatHint?.id)
            try LearningSharedScreenshots.clickResult(CGPoint(x: 112, y: 462), model: model, onOpenCorpus: { _ in })
        } else {
            _ = model.saveCurrentPhrase()
        }
        let collectionID = try #require(model.recentCollectedPhraseID)
        hub.refreshLibrary()
        #expect(hub.growthDashboard.encounterCount == 2)
        #expect(hub.growthDashboard.reviewCount == 0)
        let entry = try #require(hub.corpus.entries.first { $0.expression == "set aside" })
        #expect(entry.encounterCount == 2)
        #expect(Set(entry.contexts.compactMap(\.sentence)) == Set([first, second]))
        let collection = try #require(hub.collectionItems.first(where: { $0.id == collectionID }))
        hub.showCorpus(entry.id)
        try LearningSharedScreenshots.hub("04-corpus-contexts.png", state: hub)
        if LearningSharedScreenshots.isEnabled {
            var revisited: LingobarHubLibraryItem?
            try LearningSharedScreenshots.clickHub(LearningSharedScreenshots.revisitHistoryPoint, state: hub) { revisited = $0 }
            #expect(revisited?.sourceText == second)
            #expect(try data.lookups.load().count == 2)
        }
        hub.selectedSection = .collection
        try LearningSharedScreenshots.hub("05-collection-before-enqueue.png", state: hub)
        if LearningSharedScreenshots.isEnabled {
            try LearningSharedScreenshots.clickHub(CGPoint(x: 745, y: 580), state: hub)
            #expect(data.review.cards.count == 1)
        } else {
            #expect(data.review.enqueue(data.material(for: collection, in: hub.corpus)))
        }
        try LearningSharedScreenshots.hub("05-collection-enqueued.png", state: hub)
        if LearningSharedScreenshots.isEnabled {
            hub.showCorpus(entry.id)
            try LearningSharedScreenshots.clickHub(CGPoint(x: 828, y: 170), state: hub)
            #expect(hub.selectedSection == .review)
            #expect(data.review.phase == .practice)
            #expect(data.review.events.isEmpty)
            data.review.endPractice()
        } else {
            hub.addCorpusToReview(entry, entry.contexts.first)
        }
        #expect(data.review.cards.count == 1)
        #expect(hub.growthDashboard.dueCount == 1)

        hub.selectedSection = .home
        try LearningSharedScreenshots.hub("06-home-due.png", state: hub)
        if LearningSharedScreenshots.isEnabled {
            try LearningSharedScreenshots.clickHub(CGPoint(x: 810, y: 164), state: hub)
        } else {
            hub.startReview()
        }
        #expect(hub.selectedSection == .review)
        let card = try #require(data.review.currentCard)
        #expect(card.material.originalSentence == second)
        #expect(card.material.contexts.contains { $0.sentence == first })
        try LearningSharedScreenshots.hub("07-recall.png", state: hub)
        #expect(!data.review.score(.remembered, for: card.attempt))
        if LearningSharedScreenshots.isEnabled {
            try LearningSharedScreenshots.clickHub(CGPoint(x: 293, y: 251), state: hub)
        } else {
            data.review.reveal()
        }
        #expect(data.review.isRevealed)
        try LearningSharedScreenshots.hub("08-revealed.png", state: hub)
        if LearningSharedScreenshots.isEnabled {
            try LearningSharedScreenshots.clickHub(CGPoint(x: 628, y: 335), state: hub)
            #expect(data.review.events.first?.rating == .remembered)
        } else {
            #expect(data.review.score(.remembered, for: card.attempt))
        }
        #expect(!data.review.score(.fluent, for: card.attempt))
        try LearningSharedScreenshots.hub("09-practice-complete.png", state: hub)

        let restarted = LingobarHubState(learning: LearningSharedData(directory: directory))
        #expect(restarted.corpus.entries.first { $0.id == entry.id }?.encounterCount == 2)
        #expect(restarted.growthDashboard.dueCount == 0)
        #expect(restarted.growthDashboard.reviewCount == 1)
        #expect(restarted.growthDashboard.selfRecall.successes == 1)
        #expect(restarted.growthDashboard.objectiveAccuracy.total == 0)
        try LearningSharedScreenshots.hub("10-home-reloaded.png", state: restarted)
        if LearningSharedScreenshots.isEnabled {
            let source = try #require(restarted.growthDashboard.recentSources.first)
            try LearningSharedScreenshots.clickHub(CGPoint(x: 545, y: 420), state: restarted)
            switch source.id.kind {
            case .corpus:
                #expect(restarted.selectedSection == .corpus)
                #expect(restarted.selectedCorpusID == source.id.recordID)
            case .collection:
                #expect(restarted.selectedSection == .collection)
                #expect(restarted.selectedCollectionID == source.id.recordID)
            case .history:
                #expect(restarted.selectedSection == .history)
                #expect(restarted.selectedHistoryID == source.id.recordID)
            }
            try LearningSharedScreenshots.hub("11-home-to-source.png", state: restarted)
        }
        #expect(restarted.learning.review.remove(card.id))
        #expect(restarted.learning.review.cards.isEmpty)
        #expect(restarted.growthDashboard.reviewCount == 1)
        let afterQueueRemoval = LearningSharedData(directory: directory)
        #expect(afterQueueRemoval.review.cards.isEmpty)
        #expect(afterQueueRemoval.review.events.count == 1)
        let oldHistoryItem = try #require(restarted.historyItems.first { $0.id == firstHistory.id })
        restarted.delete(oldHistoryItem)
        #expect(restarted.learning.review.events.isEmpty)
        #expect(restarted.learning.review.cards.isEmpty)
        #expect(!restarted.historyItems.contains { $0.id == oldHistoryItem.id })
        #expect(restarted.growthDashboard.encounterCount == 1)
        #expect(!restarted.corpus.entries.flatMap(\.contexts).contains { $0.sentence == first })
        #expect(restarted.collectionItems.contains { $0.id == collectionID })

        restarted.clearLearningData()
        let cleared = LingobarHubState(learning: LearningSharedData(directory: directory))
        #expect(cleared.collectionItems.isEmpty)
        #expect(cleared.historyItems.isEmpty)
        #expect(cleared.corpus.entries.isEmpty)
        #expect(cleared.lookups.isEmpty)
        #expect(cleared.learning.review.cards.isEmpty)
        #expect(cleared.learning.review.events.isEmpty)
        try LearningSharedScreenshots.hub("12-home-after-clear.png", state: cleared)
        for filename in ["phrases.json", "history.json", "learning-lookups.json", "learning-review.json"] {
            let file = directory.appending(path: filename)
            if FileManager.default.fileExists(atPath: file.path) {
                #expect(!(try String(contentsOf: file, encoding: .utf8)).contains("set aside"))
            }
        }
    }

    @Test
    func newSnapshotsWithoutLookupsDoNotBecomeLegacyEncounters() async throws {
        let directory = FileManager.default.temporaryDirectory.appending(path: UUID().uuidString)
        defer { try? FileManager.default.removeItem(at: directory) }
        let data = LearningSharedData(directory: directory)
        let model = makeViewModel(data)
        model.present(
            selection: "steep",
            sourceAppName: "Fixture",
            requestedActionID: "translate",
            recordsLearningEncounter: false
        )
        try await waitForResult(model)

        let record = try #require(data.history.load().first)
        #expect(record.usesLearningLookupLedger == true)
        let hub = LingobarHubState(learning: LearningSharedData(directory: directory))
        #expect(hub.corpus.entries.first(where: { $0.expression == "steep" })?.encounterCount == 0)
        #expect(hub.lookups.isEmpty)
        #expect(hub.growthDashboard.encounterCount == 0)
        #expect(hub.corpus.repeatHint(for: "steep") == nil)

        var legacy = record
        legacy.usesLearningLookupLedger = nil
        let oldIndex = CorpusIndex(history: [legacy], collection: [])
        #expect(oldIndex.entries.first(where: { $0.expression == "steep" })?.encounterCount == 1)
        #expect(oldIndex.repeatHint(for: "steep") == nil)
    }

    @Test
    func sourceDeletionStopsWhenReviewCannotBePurged() async throws {
        let directory = FileManager.default.temporaryDirectory.appending(path: UUID().uuidString)
        defer { try? FileManager.default.removeItem(at: directory) }
        let data = LearningSharedData(directory: directory)
        let model = makeViewModel(data)
        model.present(selection: "steep", sourceAppName: "Fixture", requestedActionID: "translate")
        try await waitForResult(model)
        let item = try #require(LingobarHubLibrary.historyItems(from: data.history.load()).first)
        let ledger = directory.appending(path: "learning-review.json")
        try Data("invalid fixture".utf8).write(to: ledger)
        #expect(throws: (any Error).self) { try data.delete(item) }
        #expect(try data.history.load().map(\.id) == [item.id])
        #expect(try data.lookups.load().count == 1)
        try FileManager.default.removeItem(at: ledger)
        try data.delete(item)
        #expect(try data.history.load().isEmpty)
        #expect(try data.lookups.load().isEmpty)
    }

    private func makeViewModel(_ data: LearningSharedData) -> LingobarViewModel {
        LingobarViewModel(store: data.phrases, historyStore: data.history, learningLookupStore: data.lookups) {
            makePreviewClient()
        }
    }

    private func makePreviewClient() -> OpenAICompatibleClient {
        LearningSharedPreview.client(configuration: AIProviderConfiguration(
            apiToken: "offline-fixture",
            baseURLString: "https://learning-preview.invalid/v1",
            model: "learning-fixture"
        ))
    }

    private func waitForResult(_ model: LingobarViewModel) async throws {
        for _ in 0..<100 {
            if !model.isLoading { break }
            try await Task.sleep(for: .milliseconds(20))
        }
        try #require(model.status == "AI 完成")
    }
}
