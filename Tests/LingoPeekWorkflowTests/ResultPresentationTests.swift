import AppKit
import LingobarCore
import Testing
@testable import LingoPeekApp

struct ResultPresentationTests {
    @Test
    func exampleSummaryAndFirstRowOnlyAppearOnceWithTheirSituation() {
        let first = "Set aside a few minutes."
        let output = result(first, rows: [
            LingobarRow("安排时间", first), LingobarRow("准备预算", "We set aside money for school.")
        ])
        let presentation = ResultPresentation(result: output, action: .examples, singleWord: false)
        #expect(presentation.primaryText == first)
        #expect(presentation.rows.map(\.label) == ["安排时间", "准备预算"])
    }

    @Test
    func sentenceIncludesWholeTranslationBeforeAnIsolatedPhrase() {
        let output = result("玛雅留出二十分钟读书。", rows: [
            LingobarRow("释义", "留出时间"), LingobarRow("原文", "Maya set aside twenty minutes to read.")
        ])
        let presentation = ResultPresentation(result: output, action: .translate, singleWord: false)
        #expect(presentation.primaryText == output.summary)
        #expect(presentation.rows.map(\.value) == [output.summary, "留出时间"])
    }

    @Test
    func keepsDistinctTranslationsAndTheDictionaryDefinitionFirst() {
        let sentence = result("概述", rows: [
            LingobarRow("意译", "译文 1"), LingobarRow("书面", "译文 2"),
            LingobarRow("通用", "译文 1"), LingobarRow("语感", "说明")
        ])
        let multiple = ResultPresentation(result: sentence, action: .translate, singleWord: false)
        #expect(multiple.primaryText == "译文 1")
        #expect(multiple.rows.map(\.label) == ["通用", "书面"])
        let word = result("陡", rows: [LingobarRow("释义", "陡峭的"), LingobarRow("词性", "形容词")])
        let definition = ResultPresentation(result: word, action: .translate, singleWord: true)
        #expect(definition.primaryText == "陡峭的")
        #expect(definition.rows.map(\.label) == ["释义"])
    }

    @Test @MainActor
    func copiedRewriteAlwaysMatchesTheRecommendation() throws {
        let directory = FileManager.default.temporaryDirectory.appending(path: UUID().uuidString)
        defer { try? FileManager.default.removeItem(at: directory) }
        let pasteboard = NSPasteboard.withUniqueName()
        defer { pasteboard.releaseGlobally() }
        let model = LingobarViewModel(
            store: PhraseStore(fileURL: directory.appending(path: "phrases.json")),
            historyStore: LingobarHistoryStore(fileURL: directory.appending(path: "history.json")),
            pasteboard: pasteboard, makeAIClient: { nil }
        )
        let recommended = "I need ten minutes to read."
        let alternate = "I would like ten minutes to read."
        for label in ["主要版本", "推荐", "Primary"] {
            let output = result("I need time to read.", rows: [
                LingobarRow("正式", alternate), LingobarRow(label, recommended), LingobarRow("简洁", recommended)
            ])
            model.presentSnapshot(
                sourceText: "我需要十分钟读书。", sourceAppName: "Fixture", sourceAction: .rewrite, resultSnapshot: output
            )
            #expect(model.primaryResultText == recommended)
            #expect(model.presentation.rows.map(\.value) == [alternate])
            model.copyResult()
            #expect(pasteboard.string(forType: .string) == recommended)
        }
    }

    private func result(_ summary: String, rows: [LingobarRow]) -> LingobarResult {
        LingobarResult(title: "测试", shortcut: "", summary: summary, rows: rows, sideTitle: "", chips: [])
    }
}
