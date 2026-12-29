import AppKit
import Carbon.HIToolbox
import LingobarCore
import XCTest
@testable import LingoPeekApp

final class ReviewInteractionTests: XCTestCase {
    @MainActor
    func testSwitchContextsPauseResumeAndGradeWithKeyboard() throws {
        try XCTSkipUnless(LearningSharedScreenshots.isEnabled && AppSettings.usesIsolatedUITestData)
        NSApplication.shared.setActivationPolicy(.prohibited)
        let directory = FileManager.default.temporaryDirectory.appending(path: UUID().uuidString)
        defer { try? FileManager.default.removeItem(at: directory) }
        let state = LingobarHubState(learning: LearningSharedData(directory: directory))
        let review = state.learning.review
        state.selectedSection = .review
        let (window, host) = LearningSharedScreenshots.hosted(
            view: LingobarHubView(state: state, onClose: {}, onOpenAccessibility: {}, onRelaunch: { _ in }),
            size: NSSize(width: 920, height: 624)
        )
        defer { window.close() }
        window.setFrameOrigin(NSPoint(x: -2000, y: -2000))
        window.orderFrontRegardless()
        window.makeKey()
        func settle() { RunLoop.current.run(until: Date().addingTimeInterval(0.09)) }
        func click(_ x: Int, _ y: Int) throws {
            try LearningSharedScreenshots.click(CGPoint(x: x, y: y), in: window)
        }
        func press(_ key: String, code: Int, flags: NSEvent.ModifierFlags = []) throws {
            let event = try XCTUnwrap(NSEvent.keyEvent(
                with: .keyDown, location: .zero, modifierFlags: flags, timestamp: ProcessInfo.processInfo.systemUptime,
                windowNumber: window.windowNumber, context: nil, characters: key, charactersIgnoringModifiers: key,
                isARepeat: false, keyCode: UInt16(code)
            ))
            if !window.performKeyEquivalent(with: event) { window.sendEvent(event) }
            settle()
        }

        settle()
        try LearningSharedScreenshots.capture("review-empty.png", host: host)
        try click(284, 198)
        XCTAssertEqual(state.selectedSection, .home)

        let material = ReviewMaterial(
            source: .init(kind: .collection, id: UUID()), expression: "set aside",
            originalSentence: "We set aside some money for repairs.", meaning: "留出资金",
            contexts: [ReviewContext(sentence: "Maya set aside twenty minutes to read.", meaning: "留出时间")]
        )
        XCTAssertTrue(review.enqueue(material))
        state.selectedSection = .review
        settle()
        try LearningSharedScreenshots.capture("review-queue.png", host: host)
        try click(780, 252)
        XCTAssertEqual(review.cards.first?.isPaused, true)
        try LearningSharedScreenshots.capture("review-paused.png", host: host)
        try click(780, 227)
        XCTAssertEqual(review.dueCount, 1)
        try click(819, 147)
        XCTAssertEqual(review.phase, .practice)
        try press(".", code: kVK_ANSI_Period, flags: .command)
        XCTAssertEqual(review.phase, .queue)
        XCTAssertEqual(review.dueCount, 1)
        try click(819, 147)
        XCTAssertEqual(review.phase, .practice)
        try LearningSharedScreenshots.capture("review-context-original.png", host: host)
        try click(803, 163)
        XCTAssertEqual(review.selectedContext?.meaning, "留出时间")
        try LearningSharedScreenshots.capture("review-context-alternate.png", host: host)

        try press("1", code: kVK_ANSI_1)
        XCTAssertTrue(review.events.isEmpty)
        try press(" ", code: kVK_Space)
        XCTAssertTrue(review.isRevealed)
        XCTAssertEqual(review.selectedContext?.meaning, "留出时间")
        try LearningSharedScreenshots.capture("review-context-answer.png", host: host)
        try press("3", code: kVK_ANSI_3)
        XCTAssertEqual(review.phase, .completed)
        XCTAssertEqual(review.events.map(\.rating), [.remembered])
        try LearningSharedScreenshots.capture("review-completed.png", host: host)
        try click(280, 217)
        XCTAssertEqual(review.phase, .queue)
        XCTAssertEqual(review.dueCount, 0)
        try LearningSharedScreenshots.capture("review-scheduled.png", host: host)
        let reloaded = LearningSharedData(directory: directory)
        XCTAssertEqual(reloaded.review.nextDueDay, review.events.first?.nextDueDay)
    }
}
