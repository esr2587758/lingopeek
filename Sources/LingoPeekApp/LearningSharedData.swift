import Foundation
import LingobarCore

@MainActor
final class LearningSharedData {
    let phrases: PhraseStore
    let history: LingobarHistoryStore
    let lookups: CorpusLookupStore
    let review: ReviewModel

    init(directory: URL = AppSettings.learningDataDirectory) {
        phrases = PhraseStore(fileURL: directory.appending(path: "phrases.json"))
        history = LingobarHistoryStore(fileURL: directory.appending(path: "history.json"))
        lookups = CorpusLookupStore(fileURL: directory.appending(path: "learning-lookups.json"))
        review = ReviewModel(store: ReviewStore(fileURL: directory.appending(path: "learning-review.json")))
    }

    func delete(_ item: LingobarHubLibraryItem) throws {
        let source = ReviewSourceKey(kind: item.kind == .history ? .history : .collection, id: item.id)
        guard review.purge(source: source) else { throw LearningSharedDeletionError.reviewWriteFailed }
        switch item.kind {
        case .history:
            try lookups.remove(historyID: item.id)
            _ = try history.delete(id: item.id)
        case .collection:
            try phrases.save(phrases.load().filter { $0.id != item.id })
        }
    }

    func clear() throws {
        guard review.clear() else { throw LearningSharedDeletionError.reviewWriteFailed }
        try lookups.clear()
        try history.clear()
        try phrases.save([])
    }

    func material(for entry: CorpusEntry, selected context: CorpusContext?) -> ReviewMaterial {
        let selected = context ?? entry.contexts.first
        return ReviewMaterial(
            source: ReviewSourceKey(kind: .corpus, id: entry.id),
            expression: entry.expression,
            expressionKey: CorpusExpression.key(for: entry.expression),
            originalSentence: selected?.sentence ?? "",
            meaning: selected?.meaning ?? "",
            contexts: reviewContexts(for: entry, excluding: selected?.id),
            dependencies: selected?.references.map(\.reviewSourceKey) ?? []
        )
    }

    func material(for item: LingobarHubLibraryItem, in corpus: CorpusIndex) -> ReviewMaterial {
        let original = ReviewMaterial(
            collectionItem: item,
            contexts: corpus.entries.first { $0.id == CorpusExpression.id(for: item.title) }
                .map { reviewContexts(for: $0, excluding: nil) } ?? []
        )
        return ReviewMaterial(
            source: original.source,
            expression: original.expression,
            expressionKey: CorpusExpression.key(for: original.expression),
            originalSentence: original.originalSentence,
            meaning: original.meaning,
            contexts: original.contexts,
            dependencies: original.dependencies
        )
    }

    func dashboard(
        corpus: CorpusIndex,
        lookups: [CorpusLookup],
        collection: [LingobarHubLibraryItem],
        history: [LingobarHubLibraryItem]
    ) -> GrowthDashboard {
        let corpusSources = corpus.entries.map { entry in
            GrowthSource(
                id: .init(kind: .corpus, recordID: entry.id),
                text: entry.expression,
                detail: entry.contexts.first?.sentence ?? entry.contexts.first?.meaning ?? "",
                lastSeenAt: entry.lastEncounteredAt ?? entry.contexts.first?.date
            )
        }
        let corpusSourceIDs = Set(corpusSources.map(\.id.recordID))
        let historyIDs = Set(history.map(\.id))
        let encounterEvents = lookups.filter { historyIDs.contains($0.historyID) }.map { lookup in
            let sourceID = lookup.expressionIDs.first(where: corpusSourceIDs.contains).map {
                GrowthSource.ID(kind: .corpus, recordID: $0)
            } ?? GrowthSource.ID(kind: .history, recordID: lookup.historyID)
            return GrowthEvent(id: lookup.id, occurredAt: lookup.occurredAt, activity: .encounter(sourceID: sourceID))
        }
        let reviewEvents = review.events.map { event in
            GrowthEvent(
                id: event.id,
                occurredAt: event.occurredAt,
                activity: .review(
                    cardID: event.cardID,
                    sourceID: event.source.growthSourceID,
                    rating: event.rating.growthRating,
                    isCorrect: nil
                )
            )
        }
        let librarySources = (collection + history.filter { $0.source != "输入模式" }).map { item in
            GrowthSource(
                id: .init(kind: item.kind == .history ? .history : .collection, recordID: item.id),
                text: item.title,
                detail: item.note,
                lastSeenAt: item.updatedAt
            )
        }
        return GrowthDashboard(
            dueCount: review.dueCount,
            events: encounterEvents + reviewEvents,
            sources: corpusSources + librarySources
        )
    }

    private func reviewContexts(for entry: CorpusEntry, excluding selectedID: UUID?) -> [ReviewContext] {
        entry.contexts.compactMap { context in
            guard context.id != selectedID, let sentence = context.sentence else { return nil }
            return ReviewContext(sentence: sentence, meaning: context.meaning ?? "", sources: context.references.map(\.reviewSourceKey))
        }
    }
}

private enum LearningSharedDeletionError: Error {
    case reviewWriteFailed
}

private extension CorpusReference {
    var reviewSourceKey: ReviewSourceKey {
        switch self {
        case .history(let id): ReviewSourceKey(kind: .history, id: id)
        case .collection(let id): ReviewSourceKey(kind: .collection, id: id)
        }
    }
}

private extension ReviewSourceKey {
    var growthSourceID: GrowthSource.ID {
        let kind: GrowthSource.Kind = switch self.kind {
        case .corpus: .corpus
        case .collection: .collection
        case .history: .history
        }
        return .init(kind: kind, recordID: id)
    }
}

private extension ReviewRating {
    var growthRating: GrowthEvent.SelfRating {
        switch self {
        case .forgot: .forgot
        case .vague: .unsure
        case .remembered: .remembered
        case .fluent: .fluent
        }
    }
}
