import AppKit
import LingobarCore
import SwiftUI
import Testing
import XCTest
@testable import LingoPeekApp

@MainActor
private final class SilentSpeaker: PronunciationSpeaking {
    var available = true
    var calls: [(String, PronunciationSpeed)] = []
    var stops = 0
    var callbacks: [@MainActor () -> Void] = []

    func speak(_ text: String, speed: PronunciationSpeed, finished: @escaping @MainActor () -> Void) -> Bool {
        guard available else { return false }
        calls.append((text, speed))
        callbacks.append(finished)
        return true
    }

    func stop() { stops += 1 }
}

@MainActor
private struct PronunciationFixture {
    let directory: URL
    let speaker: SilentSpeaker
    let model: LingobarViewModel

    init() {
        directory = FileManager.default.temporaryDirectory.appending(path: UUID().uuidString)
        speaker = SilentSpeaker()
        model = LingobarViewModel(
            store: PhraseStore(fileURL: directory.appending(path: "phrases.json")),
            historyStore: LingobarHistoryStore(fileURL: directory.appending(path: "history.json")),
            pronunciation: PronunciationPlayer(speaker: speaker), makeAIClient: { nil }
        )
    }

    func present(_ source: String = "Maya set aside twenty minutes to read.") {
        model.presentSnapshot(
            sourceText: source, sourceAppName: "Fixture", sourceAction: .pronounce,
            resultSnapshot: LingobarResult(
                title: "发音", shortcut: "", summary: "注意 aside 的第二个音节。",
                rows: [LingobarRow("重音", "重读 side。")], sideTitle: "", chips: [],
                defaultCollectionTitle: "set aside"
            )
        )
    }
}

@MainActor
struct PronunciationTests {
    @Test
    func changingPlaybackSourceInterruptsOnlyThePreviousSpeaker() throws {
        let speaker = SilentSpeaker()
        let player = PronunciationPlayer(speaker: speaker)
        let first = UUID()
        let second = UUID()
        player.toggle(.normal, text: "Maya set aside an hour.", owner: first)
        let earlier = try #require(speaker.callbacks.first)
        player.toggle(.slow, text: "We set aside some money.", owner: second)
        player.stop(owner: first)
        earlier()
        #expect(player.speed(for: first) == nil)
        #expect(player.speed(for: second) == .slow)
        #expect(speaker.stops == 1)
        player.stopAll()
        #expect(speaker.stops == 2)
        #expect(player.speed(for: second) == nil)
    }

    @Test
    func onlyExplicitPlaybackSpeaksTheDisplayedSourceAndIgnoresLateCallbacks() throws {
        let fixture = PronunciationFixture()
        fixture.present()
        let model = fixture.model
        let speaker = fixture.speaker
        #expect(model.canPronounce)
        #expect(speaker.calls.isEmpty)
        model.togglePronunciation(.normal)
        #expect(speaker.calls.first?.0 == "Maya set aside twenty minutes to read.")
        #expect(speaker.calls.first?.1 == .normal)
        model.togglePronunciation(.slow)
        #expect(speaker.stops == 1)
        #expect(speaker.calls.last?.1 == .slow)
        #expect(PronunciationSpeed.slow.rate < PronunciationSpeed.normal.rate)
        let firstFinish = try #require(speaker.callbacks.first)
        firstFinish()
        #expect(model.playingPronunciation == .slow)
        let secondFinish = try #require(speaker.callbacks.last)
        secondFinish()
        #expect(model.playingPronunciation == nil)
    }

    @Test
    func stoppingEditingClosingChangingActionsOrServicesEndsPlayback() {
        let fixture = PronunciationFixture()
        let model = fixture.model
        let actions: [() -> Void] = [
            { model.togglePronunciation(.normal) }, { model.updateSelectedText("A new sentence.") },
            { model.cancelPendingRequests() }, { model.perform(.translate) },
            { model.aiServiceDidChange() }, { model.presentSelectionLauncher(selection: "new") }
        ]
        for (index, action) in actions.enumerated() {
            fixture.present()
            model.togglePronunciation(.normal)
            action()
            #expect(model.playingPronunciation == nil)
            #expect(fixture.speaker.stops == index + 1)
        }
        fixture.present("只有中文")
        #expect(!model.canPronounce)
        model.togglePronunciation(.slow)
        #expect(fixture.speaker.calls.count == actions.count)
        fixture.present("lantern")
        fixture.speaker.available = false
        model.togglePronunciation(.normal)
        #expect(model.playingPronunciation == nil)
        #expect(model.pronunciationError?.contains("英语语音") == true)
        model.cancelPendingRequests()
        #expect(model.pronunciationError == nil)
    }
}

final class PronunciationInteractionTests: XCTestCase {
    @MainActor
    func testInlinePlaybackStopsWhenTheSentenceChangesOrDisappears() throws {
        try XCTSkipUnless(LearningSharedScreenshots.isEnabled && AppSettings.usesIsolatedUITestData)
        NSApplication.shared.setActivationPolicy(.prohibited)
        let speaker = SilentSpeaker()
        let player = PronunciationPlayer(speaker: speaker)
        let fixture = SentenceFixture()
        let (window, host) = LearningSharedScreenshots.hosted(
            view: SentenceControls(fixture: fixture, player: player), size: NSSize(width: 180, height: 50)
        )
        defer { window.close() }
        window.setFrameOrigin(NSPoint(x: -2000, y: -2000))
        window.orderFrontRegardless()
        window.makeKey()
        func settle() { RunLoop.current.run(until: Date().addingTimeInterval(0.07)) }
        settle()
        try LearningSharedScreenshots.capture("sentence-ready.png", host: host)
        try LearningSharedScreenshots.click(CGPoint(x: 58, y: 25), in: window)
        XCTAssertEqual(speaker.calls.last?.1, .normal)
        fixture.text = "We set aside some money."
        settle()
        XCTAssertEqual(speaker.stops, 1)
        try LearningSharedScreenshots.click(CGPoint(x: 122, y: 25), in: window)
        XCTAssertEqual(speaker.calls.last?.0, fixture.text)
        XCTAssertEqual(speaker.calls.last?.1, .slow)
        try LearningSharedScreenshots.capture("sentence-slow.png", host: host)
        fixture.text = ""
        settle()
        XCTAssertEqual(speaker.stops, 2)
        fixture.text = "A lantern."
        speaker.available = false
        settle()
        try LearningSharedScreenshots.click(CGPoint(x: 58, y: 25), in: window)
        try LearningSharedScreenshots.capture("sentence-unavailable.png", host: host)
        speaker.available = true
        try LearningSharedScreenshots.click(CGPoint(x: 90, y: 25), in: window)
        XCTAssertEqual(speaker.calls.last?.0, "A lantern.")
        player.stopAll()
    }

    @MainActor
    func testNormalSlowStopAndMissingVoice() throws {
        try XCTSkipUnless(LearningSharedScreenshots.isEnabled && AppSettings.usesIsolatedUITestData)
        NSApplication.shared.setActivationPolicy(.prohibited)
        let fixture = PronunciationFixture()
        fixture.present()
        let model = fixture.model
        let (window, host) = LearningSharedScreenshots.hosted(
            view: LingobarRootView(viewModel: model), size: NSSize(width: 720, height: 492)
        )
        defer { window.close() }
        window.setFrameOrigin(NSPoint(x: -2000, y: -2000))
        window.orderFrontRegardless()
        window.makeKey()
        RunLoop.current.run(until: Date().addingTimeInterval(0.1))
        let normal = CGPoint(x: 69, y: 161)
        let slow = CGPoint(x: 181, y: 161)
        try LearningSharedScreenshots.capture("pronunciation-ready.png", host: host)
        XCTAssertTrue(fixture.speaker.calls.isEmpty)
        try LearningSharedScreenshots.click(normal, in: window)
        XCTAssertEqual(model.playingPronunciation, .normal)
        try LearningSharedScreenshots.capture("pronunciation-normal.png", host: host)
        try LearningSharedScreenshots.click(slow, in: window)
        XCTAssertEqual(model.playingPronunciation, .slow)
        try LearningSharedScreenshots.capture("pronunciation-slow.png", host: host)
        try LearningSharedScreenshots.click(slow, in: window)
        XCTAssertNil(model.playingPronunciation)
        XCTAssertEqual(fixture.speaker.stops, 2)
        fixture.speaker.available = false
        try LearningSharedScreenshots.click(normal, in: window)
        XCTAssertNotNil(model.pronunciationError)
        try LearningSharedScreenshots.capture("pronunciation-unavailable.png", host: host)
    }
}

@MainActor
private final class SentenceFixture: ObservableObject {
    @Published var text = "Maya set aside twenty minutes."
}

private struct SentenceControls: View {
    @ObservedObject var fixture: SentenceFixture
    let player: PronunciationPlayer

    var body: some View {
        ZStack {
            HubColor.window
            if !fixture.text.isEmpty { SentenceAudioButton(text: fixture.text, player: player) }
        }
    }
}
