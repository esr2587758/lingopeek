import AppKit
import LingobarCore
import Testing
import XCTest
@testable import LingoPeekApp

@MainActor
private final class PhraseVoice: PronunciationSpeaking {
    var calls: [String] = []
    var stops = 0
    func speak(_ text: String, speed: PronunciationSpeed, finished: @escaping @MainActor () -> Void) -> Bool {
        calls.append(text)
        return true
    }
    func stop() { stops += 1 }
}

@MainActor
private func makeReader(_ dir: URL, speaker: PhraseVoice) -> LingobarViewModel {
    let data = LearningSharedData(directory: dir)
    return LingobarViewModel(
        store: data.phrases, historyStore: data.history, learningLookupStore: data.lookups,
        pronunciation: PronunciationPlayer(speaker: speaker)
    ) {
        LearningSharedPreview.client(configuration: AIProviderConfiguration(
            apiToken: "fixture", baseURLString: "https://learning-preview.invalid/v1", model: "fixture"
        ))
    }
}

@MainActor
struct NuanceTests {
    @Test
    func localRewritesRequireARealSavedPhraseWithWordBoundaries() {
        let saved = [
            SavedPhrase(title: "We", note: "我们", type: "短语"),
            SavedPhrase(title: "of the", note: "无意义", type: "短语"),
            SavedPhrase(title: "the meeting", note: "不使用摘抄标题", type: "文本"),
            SavedPhrase(title: "put off", note: "推迟", type: "短语"),
            SavedPhrase(title: "end up", note: "最终", type: "短语")
        ]
        let invalid = [
            LingobarRow("随意", "We discussed the meeting at the end of the day."),
            LingobarRow("正式", "Please put offers in writing."),
            LingobarRow("简洁", "Check the output offset."),
            LingobarRow("简洁", "Please check the input. Off you go.")
        ]
        #expect(FamiliarRewrite.match(alternatives: invalid, saved: saved) == nil)
        let split = LingobarRow("口语", "We put it off until Friday.")
        let inflected = LingobarRow("正式", "We ended up cancelling the meeting.")
        #expect(FamiliarRewrite.match(alternatives: invalid + [split, inflected], saved: saved) ==
                FamiliarRewrite(row: split, expression: "put off"))
        #expect(FamiliarRewrite.match(alternatives: [inflected], saved: saved)?.expression == "end up")
        #expect(FamiliarRewrite.match(alternatives: [inflected], saved: []) == nil)
    }

    @Test
    func onlyVerifiedExpressionsReachCollectionAndPlayback() {
        let source = "Could we put it off until Friday?"
        let result = LingobarResult(
            title: "语感", shortcut: "", summary: "可以推迟吗？", rows: [], sideTitle: "", chips: [],
            defaultCollectionItem: .init(title: "make up", note: "编造", type: "短语"),
            learningInsights: .init(collocations: [], phrases: [
                .init(en: "put off", zh: "推迟"), .init(en: "put it off", zh: "延后"),
                .init(en: "look after", zh: "照顾")
            ], grammarPoints: [])
        )
        let clean = result.checkingExpressions(in: source)
        #expect(clean.defaultCollectionTitle == "put off")
        #expect(clean.learningInsights.phrases.map(\.en) == ["put off"])
        #expect(ReadingExpression.extract(from: clean, source: source).first?.wording == "put it off")
        let unrelated = result.checkingExpressions(in: "The weather is nice.")
        #expect(unrelated.defaultCollectionItem?.type == "文本")
        #expect(unrelated.learningInsights.phrases.isEmpty)
    }

    @Test
    func selectionToNuanceAndInputKeepOriginalTextDistinctFromTheLemma() async throws {
        let dir = FileManager.default.temporaryDirectory.appending(path: UUID().uuidString)
        defer { try? FileManager.default.removeItem(at: dir) }
        let speaker = PhraseVoice()
        let model = makeReader(dir, speaker: speaker)
        func wait() async throws {
            for _ in 0..<100 where model.isLoading { try await Task.sleep(for: .milliseconds(20)) }
            try #require(model.canUseResult)
        }
        let source = LearningSharedPreview.examples[5]
        model.present(selection: source, requestedActionID: "translate")
        try await wait()
        #expect(model.primaryResultText == "原本指望这次更新能解决问题，结果反而更糟了。")
        #expect(model.readingExpressions.map(\.title) == ["count on", "end up"])
        model.perform(.nuance)
        try await wait()
        #expect(model.presentation.rows.map(\.label) == ["语气", "换个说法", "换个场景"])
        let second = try #require(model.readingExpressions.last)
        model.speakExpression(second, speed: .slow)
        #expect(speaker.calls == ["ended up"])
        model.collectReadingExpression(second)
        model.collectReadingExpression(second)
        let reloaded = try LearningSharedData(directory: dir).phrases.load()
        #expect(reloaded.count == 1)
        #expect(reloaded.first?.title == "end up")
        #expect(reloaded.first?.sourceText == source)
        model.updateSelectedText("This sentence is different.")
        model.speakExpression(second, speed: .normal)
        #expect(speaker.calls == ["ended up"])
        #expect(speaker.stops == 1)
        #expect(model.readingExpressions.isEmpty)
        model.present(selection: nil, requestedActionID: "nuance", prefillsClipboard: false)
        model.inputText = LearningSharedPreview.examples[6]
        model.submitInput()
        try await wait()
        #expect(model.action.builtInAction == .nuance)
        #expect(model.readingExpressions.first?.wording == "put it off")
        #expect(model.readingExpressions.first?.title == "put off")
    }
}

final class NuanceInteractionTests: XCTestCase {
    @MainActor
    func testReorderExistingAlternativeLocallyWhileCopyKeepsTheRecommendation() throws {
        try XCTSkipUnless(LearningSharedScreenshots.isEnabled && AppSettings.usesIsolatedUITestData)
        NSApplication.shared.setActivationPolicy(.prohibited)
        let dir = FileManager.default.temporaryDirectory.appending(path: UUID().uuidString)
        defer { try? FileManager.default.removeItem(at: dir) }
        let data = LearningSharedData(directory: dir)
        let board = NSPasteboard.withUniqueName()
        defer { board.releaseGlobally() }
        let model = LingobarViewModel(
            store: data.phrases, historyStore: data.history, pasteboard: board,
            makeAIClient: { XCTFail("Reordering existing results must not use a service"); return nil }
        )
        let primary = "Could we postpone it until Friday?"
        let formal = LingobarRow("正式", "Would it be possible to reschedule it for Friday?")
        let casual = LingobarRow("随意", "Can we put it off until Friday?")
        let snapshot = LingobarResult(
            title: "改写", shortcut: "", summary: primary,
            rows: [.init("主要版本", primary), formal, casual], sideTitle: "", chips: []
        )
        func open() {
            model.presentSnapshot(
                sourceText: "我们能把这件事推迟到周五吗？", sourceAppName: "Fixture",
                sourceAction: .rewrite, resultSnapshot: snapshot
            )
        }
        open()
        let (window, host) = LearningSharedScreenshots.hosted(
            view: LingobarRootView(viewModel: model), size: NSSize(width: 720, height: 492)
        )
        window.setFrameOrigin(NSPoint(x: -2200, y: -2000))
        window.orderFrontRegardless()
        window.makeKey()
        defer { window.close() }
        RunLoop.current.run(until: Date().addingTimeInterval(0.25))
        XCTAssertNil(model.familiarRewrite)
        XCTAssertEqual(model.orderedRewriteVariants, [formal, casual])
        try LearningSharedScreenshots.capture("rewrite-01-before.png", host: host)
        try data.phrases.save([SavedPhrase(title: "put off", note: "私人笔记", type: "短语")])
        open()
        let timeout = Date().addingTimeInterval(2)
        while model.familiarRewrite == nil && Date() < timeout {
            RunLoop.current.run(until: Date().addingTimeInterval(0.02))
        }
        XCTAssertEqual(model.familiarRewrite?.expression, "put off")
        XCTAssertEqual(model.orderedRewriteVariants, [casual, formal])
        XCTAssertEqual(model.result, snapshot)
        RunLoop.current.run(until: Date().addingTimeInterval(0.2))
        try LearningSharedScreenshots.capture("rewrite-02-familiar.png", host: host)
        try LearningSharedScreenshots.click(CGPoint(x: 50, y: 460), in: window)
        XCTAssertEqual(board.string(forType: .string), primary)
        open()
        model.updateSelectedText("Another question.")
        RunLoop.current.run(until: Date().addingTimeInterval(0.1))
        XCTAssertNil(model.familiarRewrite)
    }

    @MainActor
    func testReadingFromTranslationToToneAndSavingOneExpression() throws {
        try XCTSkipUnless(LearningSharedScreenshots.isEnabled && AppSettings.usesIsolatedUITestData)
        NSApplication.shared.setActivationPolicy(.prohibited)
        let dir = FileManager.default.temporaryDirectory.appending(path: UUID().uuidString)
        defer { try? FileManager.default.removeItem(at: dir) }
        let speaker = PhraseVoice()
        let model = makeReader(dir, speaker: speaker)
        model.present(selection: LearningSharedPreview.examples[5], requestedActionID: "translate")
        var opened: UUID?
        let (window, host) = LearningSharedScreenshots.hosted(
            view: LingobarRootView(viewModel: model, onOpenCollection: { opened = $0 }),
            size: NSSize(width: 720, height: 492)
        )
        window.setFrameOrigin(NSPoint(x: -2200, y: -2000))
        window.orderFrontRegardless()
        window.makeKey()
        defer { window.close() }
        func snap(_ name: String) throws {
            let limit = Date().addingTimeInterval(2)
            while model.isLoading && Date() < limit {
                RunLoop.current.run(until: Date().addingTimeInterval(0.02))
            }
            RunLoop.current.run(until: Date().addingTimeInterval(0.15))
            XCTAssertTrue(model.canUseResult)
            try LearningSharedScreenshots.capture("nuance-" + name + ".png", host: host)
        }
        try snap("01-translation")
        try LearningSharedScreenshots.click(CGPoint(x: 520, y: 80), in: window)
        try snap("02-tone")
        XCTAssertEqual(model.action.builtInAction, .nuance)
        XCTAssertEqual(model.readingExpressions.map(\.wording), ["counting on", "ended up"])
        try LearningSharedScreenshots.click(CGPoint(x: 532, y: 204), in: window)
        XCTAssertEqual(speaker.calls, ["counting on"])
        try LearningSharedScreenshots.click(CGPoint(x: 599, y: 265), in: window)
        XCTAssertEqual(speaker.calls.last, "ended up")
        XCTAssertEqual(model.playingPronunciation, .slow)
        try snap("03-slow")
        try LearningSharedScreenshots.click(CGPoint(x: 660, y: 265), in: window)
        XCTAssertEqual(try LearningSharedData(directory: dir).phrases.load().first?.title, "end up")
        try snap("04-saved")
        try LearningSharedScreenshots.click(CGPoint(x: 660, y: 265), in: window)
        XCTAssertNotNil(opened)
        XCTAssertEqual(opened, model.recentCollectedPhraseID)
        model.present(selection: LearningSharedPreview.examples[4], requestedActionID: "nuance")
        try snap("05-count")
        XCTAssertEqual(model.readingExpressions.first?.title, "count on")
        XCTAssertEqual(speaker.stops, 2)
        model.present(selection: nil, requestedActionID: "nuance", prefillsClipboard: false)
        model.inputText = LearningSharedPreview.examples[6]
        model.submitInput()
        window.setContentSize(NSSize(width: 720, height: 420))
        try snap("06-input")
        XCTAssertEqual(model.readingExpressions.first?.wording, "put it off")
        model.presentSelectionLauncher(selection: LearningSharedPreview.examples[4], sourceAppName: "Fixture")
        window.setContentSize(NSSize(width: 216, height: 46))
        RunLoop.current.run(until: Date().addingTimeInterval(0.2))
        try LearningSharedScreenshots.capture("nuance-07-launcher.png", host: host)
        XCTAssertEqual(model.launcherActions[3].builtInAction, .nuance)
        try LearningSharedScreenshots.click(CGPoint(x: 125, y: 22), in: window)
        window.setContentSize(NSSize(width: 720, height: 492))
        try snap("08-launched")
        XCTAssertEqual(model.action.builtInAction, .nuance)
    }
}
