import Foundation
import LingobarCore

@MainActor
final class LearningSharedData {
    let phrases: PhraseStore
    let history: LingobarHistoryStore
    let lookups: CorpusLookupStore
    let review: ReviewModel
    private let collectionURL: URL
    private let historyURL: URL
    private let lookupURL: URL
    private let reviewURL: URL
    private var libraryFiles: [URL] { [collectionURL, historyURL, lookupURL] }

    init(directory: URL = AppSettings.learningDataDirectory) {
        collectionURL = directory.appending(path: "phrases.json")
        historyURL = directory.appending(path: "history.json")
        lookupURL = directory.appending(path: "learning-lookups.json")
        reviewURL = directory.appending(path: "learning-review.json")
        phrases = PhraseStore(fileURL: collectionURL)
        history = LingobarHistoryStore(fileURL: historyURL)
        lookups = CorpusLookupStore(fileURL: lookupURL)
        review = ReviewModel(store: ReviewStore(fileURL: reviewURL))
    }

    struct Revision: Equatable {
        let number: UInt64
        let size: UInt64
        let modified: Date
    }

    // Stores replace files atomically. Comparing the file number as well as the
    // timestamp catches two same-size saves in a single clock tick.
    func libraryRevision() throws -> [Revision?] {
        try libraryFiles.map { file in
            do {
                let attributes = try FileManager.default.attributesOfItem(atPath: file.path)
                guard let number = attributes[.systemFileNumber] as? NSNumber,
                      let size = attributes[.size] as? NSNumber,
                      let modified = attributes[.modificationDate] as? Date else {
                    throw CocoaError(.fileReadUnknown)
                }
                return Revision(number: number.uint64Value, size: size.uint64Value, modified: modified)
            } catch CocoaError.fileReadNoSuchFile {
                return nil
            } catch CocoaError.fileNoSuchFile {
                return nil
            }
        }
    }

    /// Individual stores use atomic file replacement. Hold the originals in memory
    /// for the synchronous multi-file operation so an I/O error can be rolled back.
    /// No private sentences are written to a separate backup directory.
    private func change(_ files: [URL], perform: () throws -> Void) throws {
        let manager = FileManager.default
        let originals = try files.map { file -> (URL, Data?) in
            guard manager.fileExists(atPath: file.path) else { return (file, nil) }
            let attributes = try manager.attributesOfItem(atPath: file.path)
            guard attributes[.immutable] as? Bool != true, manager.isWritableFile(atPath: file.path) else {
                throw CocoaError(.fileWriteNoPermission)
            }
            return (file, try Data(contentsOf: file))
        }
        do {
            try perform()
        } catch {
            var restoreFailed = false
            for (file, original) in originals.reversed() {
                do {
                    if let original {
                        if (try? Data(contentsOf: file)) != original {
                            try original.write(to: file, options: .atomic)
                        }
                    } else if manager.fileExists(atPath: file.path) {
                        try manager.removeItem(at: file)
                    }
                } catch {
                    restoreFailed = true
                }
            }
            _ = review.reload()
            if restoreFailed { throw LearningSharedDeletionError.restoreFailed }
            throw error
        }
    }

    func correct(_ phrase: SavedPhrase, replacing collection: [SavedPhrase]) throws {
        try change([collectionURL, reviewURL]) {
            try phrases.save(collection)
            try review.correctCollectionItem(phrase, collection: collection)
        }
    }

    func delete(_ item: LingobarHubLibraryItem) throws {
        let source = ReviewSourceKey(kind: item.kind == .history ? .history : .collection, id: item.id)
        switch item.kind {
        case .history:
            guard try history.load().contains(where: { $0.id == item.id }) else { return }
            try change([historyURL, lookupURL, reviewURL]) {
                _ = try history.delete(id: item.id)
                try lookups.remove(historyID: item.id)
                guard review.purge(source: source) else { throw LearningSharedDeletionError.reviewWriteFailed }
            }
        case .collection:
            let current = try phrases.load()
            guard current.contains(where: { $0.id == item.id }) else { return }
            try change([collectionURL, reviewURL]) {
                try phrases.save(current.filter { $0.id != item.id })
                guard review.purge(source: source) else { throw LearningSharedDeletionError.reviewWriteFailed }
            }
        }
    }

    func clear() throws {
        try change(libraryFiles + [reviewURL]) {
            try lookups.clear()
            try history.clear()
            try phrases.save([])
            guard review.clear() else { throw LearningSharedDeletionError.reviewWriteFailed }
        }
    }

    func material(for entry: CorpusEntry, selected context: CorpusContext?) -> ReviewMaterial {
        let selected = context ?? entry.contexts.first
        return ReviewMaterial(
            source: ReviewSourceKey(kind: .corpus, id: entry.id),
            expression: entry.expression,
            expressionKey: CorpusExpression.familyKey(for: entry.expression),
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
            expressionKey: CorpusExpression.familyKey(for: original.expression),
            originalSentence: original.originalSentence,
            meaning: original.meaning,
            contexts: original.contexts,
            dependencies: original.dependencies
        )
    }

    func updatePracticeContexts(from corpus: CorpusIndex) {
        let alternates = corpus.entries.compactMap { entry -> (String, [ReviewContext])? in
            let contexts = reviewContexts(for: entry, excluding: nil)
            guard !contexts.isEmpty else { return nil }
            return (CorpusExpression.familyKey(for: entry.expression), contexts)
        }
        review.updateContexts(Dictionary(alternates, uniquingKeysWith: +))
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
                ),
                expressionKey: event.expressionKey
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

enum LearningSharedDeletionError: Error {
    case restoreFailed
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
