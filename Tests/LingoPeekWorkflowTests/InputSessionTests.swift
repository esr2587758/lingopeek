import Foundation
import LingobarCore
import Testing
@testable import LingoPeekApp

@MainActor
@Test
func wakingVisibleInputRetainsDraft() throws {
    let directory = FileManager.default.temporaryDirectory.appending(path: UUID().uuidString)
    try FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true)
    defer { try? FileManager.default.removeItem(at: directory) }
    let model = LingobarViewModel(
        store: PhraseStore(fileURL: directory.appending(path: "phrases.json")),
        historyStore: LingobarHistoryStore(fileURL: directory.appending(path: "history.json")),
        makeAIClient: { nil }
    )
    model.present(selection: nil, prefillsClipboard: false)
    #expect(!model.keepsCurrentSessionOnSelectionChange)
    model.inputText = "Please move the blue lantern today."
    #expect(model.keepsCurrentSessionOnSelectionChange)
    model.presentInputMode(reusingVisibleSession: true)
    #expect(model.inputText == "Please move the blue lantern today.")
}

@MainActor
@Test
func selectionPollingPreservesPinnedAndFollowUpSessions() throws {
    let directory = FileManager.default.temporaryDirectory.appending(path: UUID().uuidString)
    let model = LingobarViewModel(
        store: PhraseStore(fileURL: directory.appending(path: "phrases.json")),
        historyStore: LingobarHistoryStore(fileURL: directory.appending(path: "history.json")),
        makeAIClient: { nil }
    )
    model.presentSelectionLauncher(selection: "lantern")
    #expect(!model.keepsCurrentSessionOnSelectionChange)
    model.presentSnapshot(
        sourceText: "lantern", sourceAppName: "QA", sourceAction: .translate,
        resultSnapshot: .init(title: "翻译", shortcut: "", summary: "灯笼", rows: [], sideTitle: "", chips: [])
    )
    model.togglePinned()
    #expect(model.keepsCurrentSessionOnSelectionChange)
    model.togglePinned()
    #expect(!model.keepsCurrentSessionOnSelectionChange)
    model.toggleFollowUpPane()
    #expect(model.keepsCurrentSessionOnSelectionChange)
    model.followUpDraft = "Please describe the lantern."
    model.closeFollowUp()
    #expect(model.keepsCurrentSessionOnSelectionChange)
}
