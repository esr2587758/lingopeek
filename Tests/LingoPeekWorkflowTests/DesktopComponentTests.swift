import AppKit
import Carbon.HIToolbox
import LingobarCore
import Testing
@testable import LingoPeekApp

@MainActor
@Suite(.serialized, .enabled(if: ProcessInfo.processInfo.environment["LINGOPEEK_QA_COMPONENT_TESTS"] == "1"))
struct DesktopComponentTests {
    @Test
    func dismissedLauncherIgnoresClicksUntilReselection() async throws {
        let application = NSApplication.shared
        _ = application.setActivationPolicy(.prohibited)
        try #require(AppSettings.usesIsolatedUITestData)
        try #require(ProcessInfo.processInfo.environment["LINGOPEEK_UI_TEST_SELECTION_FILE"] != nil)
        let controller = LingobarController()
        defer { controller.stop() }
        let poll = try #require(NSEvent.keyEvent(
            with: .keyUp, location: .zero, modifierFlags: [], timestamp: 0, windowNumber: 0,
            context: nil, characters: "c", charactersIgnoringModifiers: "c", isARepeat: false, keyCode: UInt16(kVK_ANSI_C)
        ))
        func gesture(endingAt x: CGFloat, clicks: Int = 1) throws {
            for (type, position) in [(NSEvent.EventType.leftMouseDown, CGFloat(10)), (.leftMouseUp, x)] {
                let event = try #require(NSEvent.mouseEvent(
                    with: type, location: CGPoint(x: position, y: 20), modifierFlags: [], timestamp: 0,
                    windowNumber: 0, context: nil, eventNumber: 0, clickCount: clicks, pressure: 1
                ))
                controller.handleSelectionEvent(event)
            }
            RunLoop.current.run(until: Date().addingTimeInterval(0.16))
            controller.handleSelectionEvent(poll)
        }

        try gesture(endingAt: 85)
        let panel = try await findPanel(in: application)
        defer { panel.orderOut(nil) }
        try capture("launcher-first.png", panel: panel)
        try gesture(endingAt: 10)
        #expect(!panel.isVisible)
        try gesture(endingAt: 85)
        try #require(panel.isVisible)
        try LearningSharedScreenshots.click(CGPoint(x: 195, y: 23), in: panel)
        try #require(!panel.isVisible)
        try gesture(endingAt: 11)
        controller.handleSelectionEvent(poll)
        #expect(!panel.isVisible)
        try gesture(endingAt: 10, clicks: 2)
        #expect(panel.isVisible)
        try capture("launcher-reselected.png", panel: panel)
    }

    @Test
    func inputPanelOnlyClosesWhenItLosesFocusWhileEmpty() async throws {
        let application = NSApplication.shared
        _ = application.setActivationPolicy(.prohibited)
        let defaults = UserDefaults.standard
        let arguments = defaults.volatileDomain(forName: UserDefaults.argumentDomain)
        defaults.setVolatileDomain(arguments.merging([AppSettings.showMenuBarIconKey: false]) { _, new in new }, forName: UserDefaults.argumentDomain)
        defer { defaults.setVolatileDomain(arguments, forName: UserDefaults.argumentDomain) }
        let controller = LingobarController()
        controller.start()
        defer { controller.stop() }
        let panel = try await findPanel(in: application)
        defer { panel.orderOut(nil) }
        let input = try #require(findViews(NSTextView.self, in: panel.contentView).first)
        #expect(input.string.isEmpty)
        #expect(panel.isVisible)
        try capture("01-empty-input.png", panel: panel)

        let pasteboard = NSPasteboard.withUniqueName()
        defer { pasteboard.releaseGlobally() }
        try #require(pasteboard.setString("Please move the blue lantern today.", forType: .string))
        #expect(input.readSelection(from: pasteboard, type: .string))
        try await Task.sleep(for: .milliseconds(100))
        try capture("02-draft.png", panel: panel)
        let resign = Notification(name: NSWindow.didResignKeyNotification, object: panel)
        panel.delegate?.windowDidResignKey?(resign)
        #expect(panel.isVisible)
        #expect(input.string == "Please move the blue lantern today.")

        input.insertText("", replacementRange: .init(location: 0, length: (input.string as NSString).length))
        try await Task.sleep(for: .milliseconds(100))
        panel.delegate?.windowDidResignKey?(resign)
        #expect(!panel.isVisible)
    }

    @Test
    func resultCopiesSelectionAndWholeTextToPrivatePasteboard() throws {
        let data = LearningSharedData()
        let pasteboard = try #require(AppSettings.isolatedPasteboard)
        try #require(AppSettings.actionPasteboard === pasteboard)
        let model = LingobarViewModel(store: data.phrases, historyStore: data.history)
        let summary = "蓝灯在窗边，纸风筝挂在墙上。"
        model.presentSnapshot(
            sourceText: "Maya moved the blue lantern beside the window.",
            sourceAppName: "QA fixture", sourceAction: .translate,
            resultSnapshot: .init(title: "翻译", shortcut: "", summary: summary, rows: [], sideTitle: "", chips: [])
        )
        let (window, host) = LearningSharedScreenshots.hosted(
            view: LingobarRootView(viewModel: model), size: NSSize(width: 720, height: 492)
        )
        defer { window.close() }
        window.setFrameOrigin(NSPoint(x: -2000, y: -2000))
        window.orderFrontRegardless()
        window.makeKey()
        let textView = try #require(findViews(NSTextView.self, in: host).first { $0.string == summary })
        #expect(window.makeFirstResponder(textView))
        textView.setSelectedRange(.init(location: 0, length: 2))
        let types = textView.writablePasteboardTypes
        try #require(!types.isEmpty)
        #expect(textView.writeSelection(to: pasteboard, types: types))
        #expect(pasteboard.string(forType: .string) == "蓝灯")
        try capture("03-selected-copy.png", panel: window)
        model.copyResult()
        #expect(pasteboard.string(forType: .string) == summary)
        #expect(model.status == "已复制")
        let customType = NSPasteboard.PasteboardType("com.lingopeek.qa.data")
        let originalItem = NSPasteboardItem()
        originalItem.setString("QA clipboard lantern", forType: .string)
        originalItem.setData(Data([10, 20, 30]), forType: customType)
        pasteboard.clearContents()
        try #require(pasteboard.writeObjects([originalItem]))
        let snapshot = PasteboardSnapshot(pasteboard: pasteboard)
        model.copyResult()
        snapshot.restore(to: pasteboard)
        #expect(pasteboard.string(forType: .string) == "QA clipboard lantern")
        #expect(pasteboard.data(forType: customType) == Data([10, 20, 30]))
    }

    @Test
    func pinKeepsResultVisibleUntilUnlockedAndEscaped() async throws {
        let application = NSApplication.shared
        _ = application.setActivationPolicy(.prohibited)
        let controller = LingobarController()
        controller.present()
        let panel = try await findPanel(in: application)
        defer { panel.orderOut(nil) }
        for _ in 0..<30 {
            if findViews(NSTextView.self, in: panel.contentView).contains(where: { $0.string.contains("测试释义") }) { break }
            try await Task.sleep(for: .milliseconds(30))
        }
        try #require(findViews(NSTextView.self, in: panel.contentView).contains { $0.string.contains("测试释义") })
        panel.delegate?.windowDidResignKey?(Notification(name: NSWindow.didResignKeyNotification, object: panel))
        #expect(panel.isVisible)
        try capture("04-pin-before.png", panel: panel)
        try LearningSharedScreenshots.click(CGPoint(x: 646, y: 22), in: panel)
        try capture("05-pin-fixed.png", panel: panel)
        sendEscape(to: panel)
        try #require(panel.isVisible)
        try LearningSharedScreenshots.click(CGPoint(x: 646, y: 22), in: panel)
        try capture("06-pin-unlocked.png", panel: panel)
        sendEscape(to: panel)
        #expect(!panel.isVisible)
        controller.present()
        #expect(panel.isVisible)
        try LearningSharedScreenshots.click(CGPoint(x: 698, y: 22), in: panel)
        #expect(!panel.isVisible)
    }

    @Test
    func localServerFailureCanRetryCurrentAction() async throws {
        let path = try #require(ProcessInfo.processInfo.environment["LINGOPEEK_QA_COMPONENT_MOCK_RUN"])
        let client = try #require(AppSettings.makeAIClient())
        try #require(client.configuration.normalizedBaseURL?.host == "127.0.0.1")
        try Data("1".utf8).write(to: URL(fileURLWithPath: path).appending(path: "fail-next"))
        let data = LearningSharedData()
        let model = LingobarViewModel(store: data.phrases, historyStore: data.history, makeAIClient: { client })
        let sentence = "Maya moved the blue lantern beside the window."
        model.present(selection: sentence, sourceAppName: "QA fixture", requestedActionID: "translate")
        try await waitForStatus("AI 不可用", model: model)
        let (window, _) = LearningSharedScreenshots.hosted(
            view: LingobarRootView(viewModel: model), size: NSSize(width: 720, height: 492)
        )
        defer { window.close() }
        window.setFrameOrigin(NSPoint(x: -2000, y: -2000))
        window.orderFrontRegardless()
        window.makeKey()
        try capture("07-server-failure.png", panel: window)
        model.perform(.translate)
        try await waitForStatus("AI 完成", model: model)
        try capture("08-server-recovered.png", panel: window)
        #expect(model.result.summary.contains("测试译文"))
        #expect(try data.history.load().filter { $0.sourceText == sentence }.count == 1)
    }

    @Test
    func followUpAnchorRepeatedlySwitchesInHostedView() async throws {
        let model = makeFollowUpModel()
        let window = hostFollowUpPanel(model)
        defer { closeFollowUpTestWindow(window) }
        try capture("10-anchor-initial.png", panel: window)
        for anchored in [false, true, false, true] {
            try LearningSharedScreenshots.click(CGPoint(x: 835, y: 23), in: window)
            try #require(model.isFollowUpContextAnchored == anchored)
            if !anchored { try capture("11-anchor-free.png", panel: window) }
            if !anchored {
                #expect(model.followUpSendScope == "仅发送你输入的问题")
            }
        }
        try capture("12-anchor-relocked.png", panel: window)
    }

    @Test
    func followUp503KeepsQuestionAndFocusForRetry() async throws {
        let run = try mockRun()
        try Data().write(to: run.appending(path: "fail-next"))
        let question = "Please describe the lantern."
        let model = makeFollowUpModel()
        model.submitFollowUp(question)
        try await waitForStatus("追问失败", model: model)
        try #require(model.followUpDraft == question)
        try checkFollowUpFocusAfterFailure(model, question: question)

        try Data("follow-up-anchored".utf8).write(to: run.appending(path: "hold-next"))
        model.submitFollowUp()
        try await waitForMockLog("held follow-up-anchored")
        model.submitFollowUp(question)
        #expect(model.followUpThread.count == 1)
        try Data().write(to: run.appending(path: "release-held"))
        try await waitForStatus("追问完成", model: model)
        #expect(model.followUpThread.map(\.question) == [question])
        #expect(model.followUpThread.first?.isSuccessful == true)
        let window = hostFollowUpPanel(model)
        try capture("15-follow-up-recovered.png", panel: window)
        closeFollowUpTestWindow(window)
        model.toggleFollowUpContextAnchor()
        try #require(!model.isFollowUpContextAnchored)
        try Data("follow-up-free".utf8).write(to: run.appending(path: "hold-next"))
        model.submitFollowUp(question)
        try await waitForMockLog("held follow-up-free")
        model.cancelPendingRequests()
        try Data().write(to: run.appending(path: "release-held"))
        try await waitForMockLog("200 follow-up-free")
        try await Task.sleep(for: .milliseconds(220))
        #expect(model.followUpThread.isEmpty)
        #expect(model.followUpDraft == question)
        #expect(model.status == "已取消追问")
    }

    private func checkFollowUpFocusAfterFailure(_ model: LingobarViewModel, question: String) throws {
        model.isFollowUpLoading = true
        let window = hostFollowUpPanel(model)
        defer { closeFollowUpTestWindow(window) }
        RunLoop.current.run(until: Date().addingTimeInterval(0.08))
        model.isFollowUpLoading = false
        RunLoop.current.run(until: Date().addingTimeInterval(0.14))
        try capture("14-follow-up-503.png", panel: window)
        #expect((window.firstResponder as? NSTextView)?.string == question)
    }

    private func makeFollowUpModel() -> LingobarViewModel {
        let data = LearningSharedData()
        let model = LingobarViewModel(store: data.phrases, historyStore: data.history)
        model.presentSnapshot(
            sourceText: "Maya moved the blue lantern beside the window.",
            sourceAppName: "QA fixture", sourceAction: .translate,
            resultSnapshot: .init(title: "翻译", shortcut: "", summary: "蓝灯在窗边。", rows: [], sideTitle: "", chips: [])
        )
        model.toggleFollowUpPane()
        return model
    }

    private func hostFollowUpPanel(_ model: LingobarViewModel) -> NSWindow {
        _ = NSApplication.shared.setActivationPolicy(.prohibited)
        let (window, _) = LearningSharedScreenshots.hosted(
            view: LingobarRootView(viewModel: model), size: NSSize(width: 1154, height: 500)
        )
        window.setFrameOrigin(NSPoint(x: -2000, y: -2000))
        window.orderFrontRegardless()
        window.makeKey()
        return window
    }

    private func closeFollowUpTestWindow(_ window: NSWindow) {
        // Detach the hosted editor before AppKit tears down the offscreen window.
        window.contentView = nil
        window.orderOut(nil)
    }

    @Test
    func escapeWhileRequestIsInFlightDiscardsLateResult() async throws {
        let run = try mockRun()
        try Data("dictionary".utf8).write(to: run.appending(path: "hold-next"))
        let application = NSApplication.shared
        _ = application.setActivationPolicy(.prohibited)
        let controller = LingobarController()
        controller.present()
        let panel = try await findPanel(in: application)
        defer { panel.orderOut(nil) }
        try await waitForMockLog("held dictionary")
        sendEscape(to: panel)
        #expect(!panel.isVisible)
        try Data().write(to: run.appending(path: "release-held"))
        try await waitForMockLog("200 dictionary")
        try await Task.sleep(for: .milliseconds(220))
        #expect(try LearningSharedData().history.load().isEmpty)
        #expect(!panel.isVisible)
    }

    @Test
    func markedInputCommitsAndKeepsNamedPasteboardUsable() async throws {
        let application = NSApplication.shared
        _ = application.setActivationPolicy(.prohibited)
        let defaults = UserDefaults.standard
        let arguments = defaults.volatileDomain(forName: UserDefaults.argumentDomain)
        defaults.setVolatileDomain(arguments.merging([AppSettings.showMenuBarIconKey: false]) { _, new in new }, forName: UserDefaults.argumentDomain)
        defer { defaults.setVolatileDomain(arguments, forName: UserDefaults.argumentDomain) }
        let controller = LingobarController()
        controller.start()
        defer { controller.stop() }
        let panel = try await findPanel(in: application)
        defer { panel.orderOut(nil) }
        let input = try #require(findViews(NSTextView.self, in: panel.contentView).first)
        try #require(panel.makeFirstResponder(input))
        let currentSelection = NSRange(location: NSNotFound, length: 0)
        input.setMarkedText("lan", selectedRange: NSRange(location: 3, length: 0), replacementRange: currentSelection)
        try #require(input.hasMarkedText())
        try capture("12-ime-marked.png", panel: panel)
        try #require(panel.isVisible)
        try #require(input.hasMarkedText())
        try #require(panel.firstResponder === input)
        sendEscape(to: panel)
        try #require(panel.isVisible)
        #expect(!input.hasMarkedText())
        #expect(input.string.isEmpty)
        input.setMarkedText("lan", selectedRange: NSRange(location: 3, length: 0), replacementRange: currentSelection)
        input.insertText("蓝灯", replacementRange: currentSelection)
        #expect(!input.hasMarkedText())
        #expect(input.string == "蓝灯")
        let pasteboard = NSPasteboard.withUniqueName()
        defer { pasteboard.releaseGlobally() }
        try #require(pasteboard.setString("在窗边。", forType: .string))
        #expect(input.readSelection(from: pasteboard, type: .string))
        #expect(input.string == "蓝灯在窗边。")
        #expect(panel.firstResponder === input)
        try capture("13-ime-committed-pasted.png", panel: panel)
    }

    private func mockRun() throws -> URL {
        let path = try #require(ProcessInfo.processInfo.environment["LINGOPEEK_QA_COMPONENT_MOCK_RUN"])
        return URL(fileURLWithPath: path)
    }

    private func waitForMockLog(_ message: String) async throws {
        let path = try #require(ProcessInfo.processInfo.environment["LINGOPEEK_QA_COMPONENT_MOCK_LOG"])
        let url = URL(fileURLWithPath: path)
        for _ in 0..<70 {
            if (try? String(contentsOf: url, encoding: .utf8))?.contains(message) == true { return }
            try await Task.sleep(for: .milliseconds(30))
        }
        Issue.record("Mock did not emit \(message)")
        throw CocoaError(.fileReadUnknown)
    }

    @Test
    func forwardsWindowDragAndKeepsReopenedPanelInsideScreenEdges() async throws {
        let application = NSApplication.shared
        _ = application.setActivationPolicy(.prohibited)
        let dragWindow = DragProbeWindow(contentRect: NSRect(x: 0, y: 0, width: 120, height: 40),
                                         styleMask: .borderless, backing: .buffered, defer: false)
        dragWindow.isReleasedWhenClosed = false
        defer { dragWindow.close() }
        let handle = DraggableHandleView(frame: dragWindow.contentRect(forFrameRect: dragWindow.frame))
        dragWindow.contentView = handle
        let event = try #require(NSEvent.mouseEvent(with: .leftMouseDown, location: NSPoint(x: 20, y: 20),
                                                     modifierFlags: [], timestamp: 0, windowNumber: dragWindow.windowNumber,
                                                     context: nil, eventNumber: 0, clickCount: 1, pressure: 1))
        handle.mouseDown(with: event)
        #expect(dragWindow.forwardedMouseDown === event)

        let suite = "com.lingopeek.qa.panel.\(UUID())"
        let defaults = try #require(UserDefaults(suiteName: suite))
        defer { defaults.removePersistentDomain(forName: suite) }
        let controller = LingobarController(panelDefaults: defaults)
        controller.present()
        let panel = try await findPanel(in: application)
        defer { panel.orderOut(nil) }
        let screen = try #require(panel.screen ?? NSScreen.main)
        let frame = screen.visibleFrame
        let allowedFrame = frame.insetBy(dx: 24, dy: 24)
        let availableX = allowedFrame.width - panel.frame.width
        let availableY = allowedFrame.height - panel.frame.height
        if availableX > 0, availableY > 0 {
            for progress in [0.0, 0.15, 0.4, 0.75, 1.0] {
                let origin = NSPoint(x: allowedFrame.minX + availableX * progress,
                                     y: allowedFrame.minY + availableY * progress)
                panel.setFrameOrigin(origin)
                controller.windowDidMove(Notification(name: NSWindow.didMoveNotification, object: panel))
                #expect(abs(panel.frame.minX - origin.x) <= 1)
                #expect(abs(panel.frame.minY - origin.y) <= 1)
                #expect(abs(defaults.double(forKey: "Lingobar.savedPanelOriginX") - Double(panel.frame.minX)) <= 1)
                #expect(abs(defaults.double(forKey: "Lingobar.savedPanelOriginY") - Double(panel.frame.minY)) <= 1)
            }
            try capture("09-continuous-geometry.png", panel: panel)
        }
        let points = [NSPoint(x: frame.minX + 1, y: frame.midY), NSPoint(x: frame.maxX - 1, y: frame.midY),
                      NSPoint(x: frame.midX, y: frame.minY + 1), NSPoint(x: frame.midX, y: frame.maxY - 1)]
        for origin in points {
            panel.setFrameOrigin(origin)
            controller.windowDidMove(Notification(name: NSWindow.didMoveNotification, object: panel))
            controller.hide()
            controller.present()
            #expect(allowedFrame.contains(panel.frame))
        }
        try capture("09-reopened-at-edge.png", panel: panel)
    }

    @Test
    func recognizesDefaultHotKeyCombinationsInNativeEvents() throws {
        for (key, code, expected) in [("l", kVK_ANSI_L, LingobarHotKey.default), ("s", kVK_ANSI_S, .defaultSelection)] {
            let event = try #require(NSEvent.keyEvent(with: .keyDown, location: .zero, modifierFlags: [.command, .option],
                                                      timestamp: 0, windowNumber: 0, context: nil, characters: key,
                                                      charactersIgnoringModifiers: key, isARepeat: false, keyCode: UInt16(code)))
            #expect(LingobarHotKey(event: event) == expected)
        }
    }

    private func waitForStatus(_ status: String, model: LingobarViewModel) async throws {
        for _ in 0..<45 {
            if model.status == status { return }
            try await Task.sleep(for: .milliseconds(40))
        }
        try #require(model.status == status)
    }

    private func sendEscape(to panel: NSPanel) {
        if let event = NSEvent.keyEvent(with: .keyDown, location: .zero, modifierFlags: [], timestamp: 0,
                                        windowNumber: panel.windowNumber, context: nil, characters: "\u{1b}",
                                        charactersIgnoringModifiers: "\u{1b}", isARepeat: false, keyCode: UInt16(kVK_Escape)) {
            panel.sendEvent(event)
        }
    }

    private func findPanel(in application: NSApplication) async throws -> NSPanel {
        for _ in 0..<30 {
            if let panel = application.windows.first(where: { $0.title == "Lingobar" && $0.isVisible }) as? NSPanel {
                return panel
            }
            try await Task.sleep(for: .milliseconds(20))
        }
        throw CocoaError(.fileReadNoSuchFile)
    }

    private func findViews<View: NSView>(_ type: View.Type, in root: NSView?) -> [View] {
        guard let root else { return [] }
        return (root as? View).map { [$0] } ?? root.subviews.flatMap { findViews(type, in: $0) }
    }

    private func capture(_ filename: String, panel: NSWindow) throws {
        guard let path = ProcessInfo.processInfo.environment["LINGOPEEK_QA_COMPONENT_EVIDENCE"] else { return }
        let content = try #require(panel.contentView)
        content.layoutSubtreeIfNeeded()
        let bitmap = try #require(content.bitmapImageRepForCachingDisplay(in: content.bounds))
        content.cacheDisplay(in: content.bounds, to: bitmap)
        let png = try #require(bitmap.representation(using: .png, properties: [:]))
        try png.write(to: URL(fileURLWithPath: path).appending(path: filename), options: .atomic)
    }
}

private final class DragProbeWindow: NSWindow {
    var forwardedMouseDown: NSEvent?

    override func performDrag(with event: NSEvent) {
        forwardedMouseDown = event
    }
}
