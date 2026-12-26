import AppKit
import LingobarCore
import SwiftUI
import Testing
@testable import LingoPeekApp

@MainActor
struct CorpusReadingEvidence {
    @Test
    func renderCorpusInBothAppearances() throws {
        let environment = ProcessInfo.processInfo.environment
        guard let output = environment["LINGOPEEK_CORPUS_EVIDENCE"] else { return }
        let directory = URL(fileURLWithPath: output, isDirectory: true)
        let fixture = FileManager.default.temporaryDirectory.appending(path: UUID().uuidString)
        defer { try? FileManager.default.removeItem(at: fixture) }
        let data = try seed(fixture)
        if let seedOutput = environment["LINGOPEEK_CORPUS_SEED"] {
            let destination = URL(fileURLWithPath: seedOutput, isDirectory: true)
            for file in try FileManager.default.contentsOfDirectory(at: fixture, includingPropertiesForKeys: nil) {
                try Data(contentsOf: file).write(to: destination.appending(path: file.lastPathComponent))
            }
        }

        NSApplication.shared.setActivationPolicy(.prohibited)
        let state = LingobarHubState(learning: data)
        state.showCorpus(CorpusExpression.id(for: "set aside"))
        #expect(state.corpus.entries.count >= 20)
        #expect(state.corpus.entries.first?.encounterCount == 2)

        for (name, width, height, appearance) in [
            ("dark-920", 920, 624, NSAppearance.Name.darkAqua),
            ("light-920", 920, 624, NSAppearance.Name.aqua),
            ("dark-760", 760, 570, NSAppearance.Name.darkAqua)
        ] {
            let (window, host) = makeWindow(state: state, width: width, height: height, appearance: appearance)
            defer { window.orderOut(nil) }
            try capture(host, to: directory.appending(path: name + ".png"))
        }

        var revisited: LingobarHubLibraryItem?
        let (window, host) = makeWindow(
            state: state, width: 920, height: 624, appearance: .darkAqua, onRelaunch: { revisited = $0 }
        )
        defer { window.orderOut(nil) }

        let scrollViews = scrollViews(in: host)
        #expect(scrollViews.count == 2)
        for scroll in scrollViews {
            #expect(scroll.scrollerStyle == .legacy)
            let thumb = try #require(scroll.verticalScroller)
            #expect(thumb.knobProportion > 0 && thumb.knobProportion < 1)
            print("Corpus legacy scroller \(scroll.frame.width) pt, knob \(thumb.knobProportion)")
        }
        let detail = try #require(scrollViews.max { $0.frame.width < $1.frame.width })
        let bottom = try #require(detail.documentView?.frame.height) - detail.contentView.bounds.height
        #expect(bottom > 0)
        detail.contentView.scroll(to: NSPoint(x: 0, y: bottom))
        detail.reflectScrolledClipView(detail.contentView)
        host.layoutSubtreeIfNeeded()
        RunLoop.current.run(until: Date().addingTimeInterval(0.1))
        try capture(host, to: directory.appending(path: "dark-920-scrolled.png"))
        try LearningSharedScreenshots.click(CGPoint(x: 280, y: 248), in: window)
        try capture(host, to: directory.appending(path: "dark-920-reselected.png"))
        try LearningSharedScreenshots.click(CGPoint(x: 828, y: 170), in: window)
        #expect(data.review.cards.first?.material.expression == "follow through")
        try capture(host, to: directory.appending(path: "dark-920-review.png"))
        try LearningSharedScreenshots.click(CGPoint(x: 486, y: 418), in: window)
        #expect(revisited?.sourceText == "It takes patience to follow through on a plan.")
        #expect(try data.lookups.load().count == 8)

        try LearningSharedScreenshots.click(CGPoint(x: 282, y: 109), in: window)
        let editor = try #require(window.firstResponder as? NSTextInputClient)
        editor.insertText("not a match", replacementRange: NSRange(location: NSNotFound, length: 0))
        settle()
        #expect(self.scrollViews(in: host).isEmpty)
        try capture(host, to: directory.appending(path: "dark-920-no-match.png"))
        try LearningSharedScreenshots.click(CGPoint(x: 784, y: 107), in: window)
        #expect(self.scrollViews(in: host).count == 2)

        try LearningSharedScreenshots.click(CGPoint(x: 270, y: 247), in: window)
        try sendKey(UInt16(125), text: String(UnicodeScalar(NSDownArrowFunctionKey)!), in: window)
        try capture(host, to: directory.appending(path: "dark-920-keyboard.png"))

        try LearningSharedScreenshots.click(CGPoint(x: 828, y: 170), in: window)
        #expect(data.review.cards.contains { $0.material.expression == "take a closer look" })

        state.showCorpus(CorpusExpression.id(for: "wrap up"))
        settle()
        try capture(host, to: directory.appending(path: "dark-920-deep-link.png"))
        let list = try #require(self.scrollViews(in: host).min { $0.frame.width < $1.frame.width })
        #expect(list.contentView.bounds.minY > 0)
        print("Corpus interaction assertions complete")
    }

    private func seed(_ directory: URL) throws -> LearningSharedData {
        let data = LearningSharedData(directory: directory)
        let longSentence = """
        Before the reading room opened, Maya set aside twenty minutes to work through a stack of field notes.         She compared the margins, checked the dates, and marked the passages that needed another look.         When the morning bell rang, she set aside a few more minutes so she could finish at her own pace.

        Later that afternoon, the librarian asked the whole group to set aside a little time for the same exercise.         Each reader chose one passage, noted a word that was new to them, and added a brief explanation in their own words.         The point was to build a routine that would still feel manageable on busy days, when an entire chapter might be too much.

        At the end of the week, Maya looked back at her notes and saw how often a small habit had been enough to help her keep going.
        """
        let now = Date(timeIntervalSince1970: 1_798_073_040)
        let examples = [
            ("set aside", longSentence, "留出，预留。此处指特意安排一段时间来整理笔记。", "阅读笔记"),
            ("set aside", "We set aside some money for repairs.", "预留一笔资金，用于维修。", "工作手册"),
            ("follow through", "It takes patience to follow through on a plan.", "坚持完成；把计划执行到底。", "学习手册"),
            ("take a closer look", "The group decided to take a closer look at the map.", "仔细看看；进一步查看。", "课堂练习"),
            ("in the meantime", "In the meantime, we can review the notes.", "与此同时；在此期间。", "学习手册"),
            ("room to grow", "The new routine gave us room to grow.", "成长的空间。", "阅读笔记"),
            ("at your own pace", "Work through the exercises at your own pace.", "按自己的节奏。", "工作手册"),
            ("make time for", "Try to make time for a walk.", "抽出时间做某事。", "课堂练习")
        ]
        for (offset, example) in examples.enumerated() {
            let (expression, sentence, meaning, source) = example
            let date = now.addingTimeInterval(-Double(offset) * 13_200)
            let result = LingobarResult(
                title: "翻译", shortcut: "", summary: meaning, rows: [], sideTitle: "", chips: [],
                defaultCollectionItem: DefaultCollectionItem(title: expression, note: meaning, type: "短语")
            )
            let record = LingobarHistoryRecord(
                action: .translate, itemType: "短语", visibleText: expression, copyText: meaning,
                note: meaning, sourceText: sentence, sourceAppName: source, resultSnapshot: result,
                createdAt: date, usesLearningLookupLedger: true
            )
            _ = try data.history.append(record)
            _ = try data.lookups.append(CorpusLookup(id: UUID(), historyID: record.id, record: record))
        }
        let words = [
            "turn out", "carry over", "keep an eye on", "fit in", "go over", "end up", "keep track",
            "work through", "pick up", "hold off", "start over", "wrap up", "point out", "write down", "look ahead"
        ]
        let saved = words.enumerated().map { offset, word in
            SavedPhrase(
                title: word, note: "合成收藏示例", type: "短语",
                createdAt: now.addingTimeInterval(-Double(offset + examples.count) * 13_200)
            )
        }
        try data.phrases.save(saved)
        return data
    }

    private func makeWindow(
        state: LingobarHubState, width: Int, height: Int, appearance: NSAppearance.Name,
        onRelaunch: @escaping (LingobarHubLibraryItem) -> Void = { _ in }
    ) -> (NSWindow, NSView) {
        _ = NSApplication.shared
        let frame = NSRect(x: -2000, y: -2000, width: width, height: height)
        let hub = LingobarHubView(state: state, onClose: {}, onOpenAccessibility: {}, onRelaunch: onRelaunch)
        let host = NSHostingView(rootView: hub)
        let window = CorpusEvidenceWindow(contentRect: frame, styleMask: .borderless, backing: .buffered, defer: false)
        window.isReleasedWhenClosed = false
        window.appearance = NSAppearance(named: appearance)
        window.backgroundColor = .clear
        window.isOpaque = false
        window.contentView = host
        window.setFrame(frame, display: false)
        window.orderFrontRegardless()
        window.makeKey()
        RunLoop.current.run(until: Date().addingTimeInterval(0.1))
        host.layoutSubtreeIfNeeded()
        for scroller in scrollViews(in: host) {
            scroller.scrollerStyle = .legacy
            scroller.autohidesScrollers = false
            scroller.tile()
            scroller.verticalScroller?.isHidden = false
            scroller.verticalScroller?.alphaValue = 1
        }
        RunLoop.current.run(until: Date().addingTimeInterval(0.1))
        host.displayIfNeeded()
        return (window, host)
    }

    private func settle() {
        RunLoop.current.run(until: Date().addingTimeInterval(0.12))
    }

    private func sendKey(_ code: UInt16, text: String, in window: NSWindow) throws {
        let event = try keyEvent(code, text: text, in: window)
        window.sendEvent(event)
        settle()
    }

    private func keyEvent(_ code: UInt16, text: String, in window: NSWindow) throws -> NSEvent {
        try #require(NSEvent.keyEvent(
            with: .keyDown, location: .zero, modifierFlags: [],
            timestamp: ProcessInfo.processInfo.systemUptime, windowNumber: window.windowNumber,
            context: nil, characters: text, charactersIgnoringModifiers: text, isARepeat: false, keyCode: code
        ))
    }

    private func scrollViews(in view: NSView) -> [NSScrollView] {
        let descendants = view.subviews.flatMap { scrollViews(in: $0) }
        return (view as? NSScrollView).map { [$0] + descendants } ?? descendants
    }

    private func capture(_ host: NSView, to url: URL) throws {
        let bitmap = try #require(host.bitmapImageRepForCachingDisplay(in: host.bounds))
        host.cacheDisplay(in: host.bounds, to: bitmap)
        let data = try #require(bitmap.representation(using: .png, properties: [:]))
        try data.write(to: url)
    }
}

private final class CorpusEvidenceWindow: NSWindow {
    override var canBecomeKey: Bool { true }
}
