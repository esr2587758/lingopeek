import Foundation
import LingobarCore
import XCTest

final class CorpusPerformanceTests: XCTestCase {
    func testIndexAndSearchRetainedHistory() {
        let history = (0..<50).compactMap { index in
            LingobarHistoryRecord.make(
                action: .translate,
                sourceText: "In workshop \(index), we set aside an hour to read.",
                sourceAppName: "Books",
                result: LingobarResult(
                    title: "翻译",
                    shortcut: "",
                    summary: "预留时间",
                    rows: [],
                    sideTitle: "",
                    chips: [],
                    defaultCollectionItem: DefaultCollectionItem(title: "set aside", note: "预留", type: "短语")
                ),
                createdAt: Date(timeIntervalSince1970: Double(index))
            )
        }
        let lookups = history.flatMap { record in
            (0..<3).map { _ in CorpusLookup(id: UUID(), historyID: record.id, record: record) }
        }

        measure(metrics: [XCTClockMetric()]) {
            let index = CorpusIndex(history: history, collection: [], lookups: lookups)
            let matches = index.filtered(query: "workshop", filter: .repeated)
            XCTAssertEqual(matches.first?.encounterCount, 150)
            XCTAssertEqual(matches.first?.contexts.count, 50)
        }
    }
}
