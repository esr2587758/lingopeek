import AppKit
import LingobarCore
import Testing
import XCTest
@testable import LingoPeekApp

@MainActor
@Suite(.serialized)
struct BeginnerJourneyTests {
    @Test
    func firstRunWelcomeIsOfferedOnlyToNewUsersAndOnlyOnce() throws {
        for (setup, library) in [(false, false), (true, false), (false, true)] {
            let suite = "com.lingopeek.tests.first-run.\(UUID())"
            let defaults = try #require(UserDefaults(suiteName: suite))
            defer { defaults.removePersistentDomain(forName: suite) }
            func offer(testing: Bool) -> Bool {
                AppDelegate.shouldShowWelcome(defaults: defaults, hasSetup: setup, hasLibrary: library, isTesting: testing)
            }
            #expect(!offer(testing: true))
            #expect(offer(testing: false) == (!setup && !library))
            #expect(!offer(testing: false))
        }
    }

    @Test
    func savingExampleTwiceIsLocalAndDoesNotInventActivity() throws {
        let directory = FileManager.default.temporaryDirectory.appending(path: UUID().uuidString)
        defer { try? FileManager.default.removeItem(at: directory) }
        let data = LearningSharedData(directory: directory)
        let hub = LingobarHubState(learning: data)
        #expect(hub.materialsSection == .home)
        #expect(try data.phrases.load().isEmpty)
        hub.collectionQuery = "missing"
        hub.collectionFilter = .type("英文")
        hub.collectStarterPhrase()
        let item = try #require(hub.selectedItem)
        #expect(item.title == StarterLesson.first.expression)
        #expect(item.sourceText == StarterLesson.first.sentence)
        #expect(item.resultSnapshot?.summary == StarterLesson.first.translation)
        #expect(hub.selectedSection == .collection)
        #expect(hub.collectionQuery.isEmpty)
        #expect(hub.collectionFilter == .all)
        hub.collectStarterPhrase()
        #expect(try data.phrases.load().map(\.id) == [item.id])
        #expect(try data.history.load().isEmpty)
        #expect(try data.lookups.load().isEmpty)
        #expect(data.review.cards.isEmpty)
        #expect(hub.growthDashboard.encounterCount == 0)
        #expect(hub.materialsSection == .corpus)
        let entry = try #require(hub.corpus.entries.first)
        #expect(entry.encounterCount == 0)
        let collected = data.material(for: item, in: hub.corpus)
        #expect(data.review.enqueue(collected))
        let card = try #require(data.review.cards.first)
        hub.addCorpusToReview(entry, entry.contexts.first)
        #expect(data.review.cards == [card])
        #expect(data.review.setPaused(true, for: card.id))
        let paused = data.review.snapshot
        hub.addCorpusToReview(entry, entry.contexts.first)
        #expect(data.review.snapshot == paused)
        #expect(hub.toastMessage?.contains("已暂停") == true)
        #expect(data.review.dueCount == 0)
        #expect(data.review.nextDueDay == nil)
    }

    @Test
    func cancellationKeepsCardsAndRatingsAndConfirmationRemovesOnlyLinkedMaterial() throws {
        let directory = FileManager.default.temporaryDirectory.appending(path: UUID().uuidString)
        defer { try? FileManager.default.removeItem(at: directory) }
        let data = LearningSharedData(directory: directory)
        let hub = LingobarHubState(learning: data)
        hub.collectStarterPhrase()
        let item = try #require(hub.selectedItem)
        #expect(data.review.enqueue(data.material(for: item, in: hub.corpus)))
        hub.startReview()
        let attempt = try #require(data.review.currentCard).attempt
        data.review.reveal()
        #expect(data.review.score(.remembered, for: attempt))
        let other = SavedPhrase(title: "lantern", note: "灯笼")
        try data.phrases.save(data.phrases.load() + [other])
        hub.refreshLibrary()
        let second = try #require(hub.collectionItems.first(where: { $0.id == other.id }))
        #expect(data.review.enqueue(data.material(for: second, in: hub.corpus)))
        let snapshot = data.review.snapshot
        hub.requestDeletion(item)
        let pending = try #require(hub.pendingDeletion)
        #expect(pending.item.id == item.id)
        #expect(pending.cardCount == 1)
        #expect(pending.eventCount == 1)
        #expect(pending.message.contains("set aside"))
        hub.pendingDeletion = nil
        #expect(try data.phrases.load().count == 2)
        #expect(LearningSharedData(directory: directory).review.snapshot == snapshot)
        hub.requestDeletion(item)
        hub.delete(try #require(hub.pendingDeletion).item)
        #expect(hub.pendingDeletion == nil)
        let reloaded = LearningSharedData(directory: directory)
        #expect(try reloaded.phrases.load().map(\.id) == [other.id])
        #expect(reloaded.review.cards.map(\.material.expression) == ["lantern"])
        #expect(reloaded.review.events.isEmpty)
    }

    @Test
    func unreadableCollectionPreventsPartialDeletion() throws {
        let directory = FileManager.default.temporaryDirectory.appending(path: UUID().uuidString)
        defer { try? FileManager.default.removeItem(at: directory) }
        let data = LearningSharedData(directory: directory)
        let hub = LingobarHubState(learning: data)
        hub.collectStarterPhrase()
        let item = try #require(hub.selectedItem)
        #expect(data.review.enqueue(data.material(for: item, in: hub.corpus)))
        let snapshot = data.review.snapshot
        let file = directory.appending(path: "phrases.json")
        let unreadable = Data("invalid fixture".utf8)
        try unreadable.write(to: file)
        #expect(throws: (any Error).self) { try data.delete(item) }
        #expect(try Data(contentsOf: file) == unreadable)
        #expect(LearningSharedData(directory: directory).review.snapshot == snapshot)
    }
}

final class BeginnerJourneyUITests: XCTestCase {
    @MainActor
    func testBackgroundDateChangesRefreshTheVisibleReviewSchedule() throws {
        try XCTSkipUnless(LearningSharedScreenshots.isEnabled && AppSettings.usesIsolatedUITestData)
        NSApplication.shared.setActivationPolicy(.prohibited)
        let directory = FileManager.default.temporaryDirectory.appending(path: UUID().uuidString)
        defer { try? FileManager.default.removeItem(at: directory) }
        let data = LearningSharedData(directory: directory)
        let writer = LearningSharedData(directory: directory)
        let state = LingobarHubState(learning: data)
        let view = LingobarHubView(state: state, onClose: {}, onOpenAccessibility: {}, onRelaunch: { _ in })
        let (window, host) = LearningSharedScreenshots.hosted(view: view, size: NSSize(width: 920, height: 624))
        defer { window.close() }
        window.setFrameOrigin(NSPoint(x: -2000, y: -2000))
        window.orderFrontRegardless()
        RunLoop.current.run(until: Date().addingTimeInterval(0.2))
        try LearningSharedScreenshots.capture("schedule-before.png", host: host)
        let material = ReviewMaterial(source: .init(kind: .collection, id: UUID()), expression: "end up",
                                      originalSentence: "We ended up staying.", meaning: "结果却")
        XCTAssertTrue(writer.review.enqueue(material))
        let card = try XCTUnwrap(writer.review.cards.first)
        func simulateChange(_ name: Notification.Name, expected: Int) {
            DispatchQueue.global().async { NotificationCenter.default.post(name: name, object: nil) }
            let deadline = Date().addingTimeInterval(2)
            while data.review.dueCount != expected && Date() < deadline {
                RunLoop.current.run(until: Date().addingTimeInterval(0.02))
            }
            XCTAssertEqual(data.review.dueCount, expected)
        }
        simulateChange(.NSCalendarDayChanged, expected: 1)
        try LearningSharedScreenshots.capture("schedule-after.png", host: host)
        state.selectedSection = .review
        RunLoop.current.run(until: Date().addingTimeInterval(0.2))
        XCTAssertTrue(writer.review.setPaused(true, for: card.id))
        simulateChange(.NSSystemTimeZoneDidChange, expected: 0)
        XCTAssertTrue(writer.review.setPaused(false, for: card.id))
        simulateChange(.NSCalendarDayChanged, expected: 1)
    }

    @MainActor
    func testFirstLessonToCollectionAndSettings() throws {
        try XCTSkipUnless(
            LearningSharedScreenshots.isEnabled && AppSettings.usesIsolatedUITestData,
            "Set LINGOPEEK_LEARNING_SCREENSHOTS and an isolated UI test directory."
        )
        NSApplication.shared.setActivationPolicy(.prohibited)
        try runLesson(size: NSSize(width: 920, height: 624), prefix: "starter-")
        try runLesson(size: NSSize(width: 760, height: 570), prefix: "starter-760-")
    }

    @MainActor
    private func runLesson(size: NSSize, prefix: String) throws {
        let directory = FileManager.default.temporaryDirectory.appending(path: UUID().uuidString)
        defer { try? FileManager.default.removeItem(at: directory) }
        let data = LearningSharedData(directory: directory)
        let state = LingobarHubState(learning: data)
        let view = LingobarHubView(state: state, onClose: {}, onOpenAccessibility: {}, onRelaunch: { _ in })
        let (window, host) = LearningSharedScreenshots.hosted(view: view, size: size)
        defer { window.close() }
        window.setFrameOrigin(NSPoint(x: -2000, y: -2000))
        window.orderFrontRegardless()
        window.makeKey()
        RunLoop.current.run(until: Date().addingTimeInterval(0.12))
        state.settings = .defaultValue
        func capture(_ step: String) throws {
            XCTAssertEqual(host.bounds.width, size.width, accuracy: 1, step)
            try LearningSharedScreenshots.capture(prefix + step + ".png", host: host)
        }

        state.chooseLessons(.basics)
        RunLoop.current.run(until: Date().addingTimeInterval(0.15))
        try capture("01-home")
        try LearningSharedScreenshots.click(CGPoint(x: 270, y: 217), in: window)
        try capture("02-reveal")
        XCTAssertTrue(try data.phrases.load().isEmpty)
        XCTAssertTrue(try data.history.load().isEmpty)
        try LearningSharedScreenshots.click(CGPoint(x: 283, y: 238), in: window)
        try capture("03-collection")
        XCTAssertEqual(state.selectedSection, .collection)
        XCTAssertEqual(state.selectedItem?.title, StarterLesson.first.expression)
        XCTAssertTrue(try data.history.load().isEmpty)
        XCTAssertTrue(data.review.cards.isEmpty)

        // The detail action is anchored to the bottom of the right pane.
        let enqueue = CGPoint(x: host.bounds.width - 174, y: host.bounds.height - 42)
        try LearningSharedScreenshots.click(enqueue, in: window)
        XCTAssertEqual(data.review.cards.count, 1)
        XCTAssertEqual(data.review.cards.first?.material.expression, StarterLesson.first.expression)
        try capture("03b-enqueued")
        try LearningSharedScreenshots.click(CGPoint(x: 65, y: 123), in: window)
        try capture("04-due")
        XCTAssertEqual(state.selectedSection, .home)
        XCTAssertEqual(state.growthDashboard.dueCount, 1)
        try LearningSharedScreenshots.click(CGPoint(x: host.bounds.width - 86, y: 271), in: window)
        XCTAssertEqual(state.selectedSection, .settings)
        XCTAssertEqual(state.selectedSettingsSectionID, .ai)
        try capture("05-ai")
        try LearningSharedScreenshots.click(CGPoint(x: 65, y: 123), in: window)
        try LearningSharedScreenshots.click(CGPoint(x: host.bounds.width - 86, y: 331), in: window)
        XCTAssertEqual(state.selectedSection, .settings)
        XCTAssertEqual(state.selectedSettingsSectionID, .permissions)
        try capture("06-permissions")
    }
}
