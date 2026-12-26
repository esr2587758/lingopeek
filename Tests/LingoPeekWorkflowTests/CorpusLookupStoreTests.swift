import Foundation
import LingobarCore
import Testing

struct CorpusLookupStoreTests {
    @Test
    func persistsUniqueLookupsAndRemovesOnlyTheRequestedHistory() throws {
        let directory = FileManager.default.temporaryDirectory.appending(path: UUID().uuidString)
        defer { try? FileManager.default.removeItem(at: directory) }
        let url = directory.appending(path: "lookups.json")
        let store = CorpusLookupStore(fileURL: url)
        let first = lookup(historyID: UUID())
        let second = lookup(historyID: UUID())
        let laterForSameHistory = lookup(historyID: first.historyID)

        #expect(try store.load().isEmpty)
        #expect(try store.append(first) == [first])
        #expect(try store.append(first) == [first])
        #expect(try store.append(second) == [first, second])
        #expect(try store.append(laterForSameHistory) == [first, second, laterForSameHistory])
        #expect(try CorpusLookupStore(fileURL: url).load() == [first, second, laterForSameHistory])
        try store.remove(historyID: first.historyID)
        #expect(try store.load() == [second])
        try store.clear()
        #expect(try store.load().isEmpty)
    }

    @Test
    func prunesEvictedHistoryOnAnAppendWithTheRetainedHistoryIDs() throws {
        let directory = FileManager.default.temporaryDirectory.appending(path: UUID().uuidString)
        defer { try? FileManager.default.removeItem(at: directory) }
        let store = CorpusLookupStore(fileURL: directory.appending(path: "lookups.json"))
        let first = lookup(historyID: UUID())
        let second = lookup(historyID: UUID())

        try store.append(first)
        #expect(try store.append(second, retaining: [second.historyID]) == [second])
        #expect(try store.load() == [second])
    }

    private func lookup(historyID: UUID) -> CorpusLookup {
        CorpusLookup(
            id: UUID(),
            historyID: historyID,
            occurredAt: Date(timeIntervalSince1970: 1.25),
            actionID: "translate",
            sourceAppName: "Books",
            expressionIDs: [CorpusExpression.id(for: "set aside")]
        )
    }
}
