import AppKit
import LingobarCore
import XCTest
@testable import LingoPeekApp

final class ResultRecoveryTests: XCTestCase {
    @MainActor
    func testSmallGrammarWindowKeepsFooterAndFollowUpBackButtonReachable() throws {
        try XCTSkipUnless(LearningSharedScreenshots.isEnabled && AppSettings.usesIsolatedUITestData)
        NSApplication.shared.setActivationPolicy(.prohibited)
        let directory = FileManager.default.temporaryDirectory.appending(path: UUID().uuidString)
        defer { try? FileManager.default.removeItem(at: directory) }
        let data = LearningSharedData(directory: directory)
        let model = LingobarViewModel(store: data.phrases, historyStore: data.history, makeAIClient: { nil })
        model.presentGrammarFixture()
        let (window, host) = LearningSharedScreenshots.hosted(
            view: LingobarRootView(viewModel: model), size: NSSize(width: 720, height: 560)
        )
        defer { window.close() }
        window.setFrameOrigin(NSPoint(x: -2000, y: -2000))
        window.orderFrontRegardless()
        window.makeKey()
        func resize(_ width: CGFloat) {
            window.setContentSize(NSSize(width: width, height: 560))
            RunLoop.current.run(until: Date().addingTimeInterval(0.24))
            XCTAssertEqual(host.bounds.size, NSSize(width: width, height: 560))
        }
        resize(720)
        let output = try XCTUnwrap(ProcessInfo.processInfo.environment["LINGOPEEK_LEARNING_SCREENSHOTS"])
        var previous: Data?
        func step(_ name: String, x: CGFloat? = nil, y: CGFloat = 193) throws {
            if let x {
                try LearningSharedScreenshots.click(CGPoint(x: x, y: y), in: window)
                RunLoop.current.run(until: Date().addingTimeInterval(0.25))
            }
            try LearningSharedScreenshots.capture(name + ".png", host: host)
            let current = try Data(contentsOf: URL(fileURLWithPath: output).appendingPathComponent(name + ".png"))
            XCTAssertNotEqual(previous, current, name)
            previous = current
        }
        let original = model.grammarResult?.sourceSentence
        try step("grammar-trunk")
        try step("grammar-first-layer", x: 643)
        try step("grammar-second-layer", x: 643)
        try step("grammar-back", x: 574)
        try step("grammar-again", x: 643)
        try step("grammar-full", x: 643)
        try step("grammar-restart", x: 653)
        try step("grammar-compact", x: 65, y: 134)
        try step("grammar-trunk-tab", x: 390, y: 134)
        XCTAssertEqual(model.grammarResult?.sourceSentence, original)
        for width in [CGFloat(916), 1072, 1154] {
            try LearningSharedScreenshots.click(CGPoint(x: 666, y: 533), in: window)
            XCTAssertTrue(model.isFollowUpOpen)
            resize(width)
            model.followUpDraft = "How do I read this?"
            try LearningSharedScreenshots.capture("follow-up-\(Int(width)).png", host: host)
            let close = CGPoint(x: width == 916 ? 52 : width - 23, y: 23)
            try LearningSharedScreenshots.click(close, in: window)
            XCTAssertFalse(model.isFollowUpOpen)
            XCTAssertEqual(model.followUpDraft, "How do I read this?")
            resize(720)
        }
    }

    @MainActor
    func testRetrySettingsEditingAndCopyUseCurrentContent() throws {
        try XCTSkipUnless(LearningSharedScreenshots.isEnabled && AppSettings.usesIsolatedUITestData)
        NSApplication.shared.setActivationPolicy(.prohibited)
        let directory = FileManager.default.temporaryDirectory.appending(path: UUID().uuidString)
        defer { try? FileManager.default.removeItem(at: directory) }
        let data = LearningSharedData(directory: directory)
        let pasteboard = NSPasteboard.withUniqueName()
        defer { pasteboard.releaseGlobally() }
        let service = FixtureService()
        let model = LingobarViewModel(
            store: data.phrases, historyStore: data.history, learningLookupStore: data.lookups,
            pasteboard: pasteboard, makeAIClient: { service.client }
        )
        let first = LearningSharedPreview.examples[0]
        let second = LearningSharedPreview.examples[1]
        model.present(selection: first, sourceAppName: "Fixture", requestedActionID: "translate")
        let root = LingobarRootView(viewModel: model, onOpenAISettings: { service.settingsRequests += 1 })
        let (window, host) = LearningSharedScreenshots.hosted(
            view: root, size: NSSize(width: 720, height: LingobarRootView.recoveryHeight)
        )
        defer { window.close() }
        window.setFrameOrigin(NSPoint(x: -2000, y: -2000))
        window.orderFrontRegardless()
        window.makeKey()

        func capture(_ name: String) throws {
            let timeout = Date().addingTimeInterval(2)
            while model.isLoading && Date() < timeout {
                RunLoop.current.run(until: Date().addingTimeInterval(0.02))
            }
            XCTAssertFalse(model.isLoading)
            let height = model.usesCompactRecoveryPanel ? LingobarRootView.recoveryHeight : 492
            window.setContentSize(NSSize(width: 720, height: height))
            RunLoop.current.run(until: Date().addingTimeInterval(0.1))
            try LearningSharedScreenshots.capture("result-" + name + ".png", host: host)
        }
        func click(_ x: Int, _ y: Int) throws {
            try LearningSharedScreenshots.click(CGPoint(x: x, y: y), in: window)
        }

        try capture("01-configuration")
        XCTAssertFalse(model.canUseResult)
        try click(120, 252)
        XCTAssertEqual(service.settingsRequests, 1)
        service.client = LearningSharedPreview.client(configuration: AIProviderConfiguration(
            apiToken: "offline-fixture", baseURLString: "https://learning-preview.invalid/v1", model: "learning-preview"
        ))
        try click(213, 252)
        try capture("02-recovered")
        XCTAssertTrue(model.canUseResult)
        XCTAssertEqual(model.primaryResultText, "玛雅留出二十分钟读书。")
        XCTAssertEqual(model.translationFocus?.title, "set aside")

        try click(181, 21)
        let editor = try XCTUnwrap(window.firstResponder as? NSTextView)
        XCTAssertEqual(editor.string, first)
        editor.insertText(second, replacementRange: NSRange(location: 0, length: (first as NSString).length))
        try capture("03-edited")
        XCTAssertEqual(model.resultIssue, .edited)
        XCTAssertFalse(model.canUseResult)
        try click(120, 252)
        try capture("04-regenerated")
        XCTAssertEqual(model.primaryResultText, "我们留出了一些钱用于维修。")
        try click(50, 460)
        XCTAssertEqual(pasteboard.string(forType: .string), "我们留出了一些钱用于维修。")

        model.aiServiceDidChange()
        try capture("05-service")
        XCTAssertFalse(model.canUseResult)
        XCTAssertTrue(model.usesCompactRecoveryPanel)
        model.present(selection: LearningSharedPreview.examples[3], sourceAppName: "Fixture", requestedActionID: "translate")
        try capture("06-word")
        XCTAssertTrue(model.isSingleWordTranslation)
        XCTAssertTrue(model.followUpSuggestions.first?.contains("词") == true)
        let recommended = "I need ten minutes to read."
        let rewrite = LingobarResult(
            title: "改写", shortcut: "", summary: "I need time to read.",
            rows: [LingobarRow("主要版本", recommended), LingobarRow("正式", "I would like ten minutes to read.")],
            sideTitle: "", chips: []
        )
        model.presentSnapshot(sourceText: "我需要十分钟读书。", sourceAppName: "Fixture", sourceAction: .rewrite, resultSnapshot: rewrite)
        try capture("07-rewrite")
        try click(50, 460)
        XCTAssertEqual(pasteboard.string(forType: .string), recommended)
    }
}

@MainActor
private final class FixtureService {
    var client: OpenAICompatibleClient?
    var settingsRequests = 0
}
