import AppKit
import LingobarCore
import Testing
@testable import LingoPeekApp

@MainActor
@Suite(.serialized)
struct WorkflowTests {
    @Test
    func editingOrClearingTheSourceBlocksOldActionsUntilRegeneration() async throws {
        let fixture = try WorkflowFixture()
        defer { fixture.cleanUp() }
        let model = fixture.model
        model.presentSnapshot(
            sourceText: WorkflowFixture.sentence, sourceAppName: "Fixture", sourceAction: .translate,
            resultSnapshot: WorkflowFixture.translation("older result")
        )
        model.toggleFollowUpPane()
        model.toggleFollowUpContextAnchor()
        model.followUpDraft = "unsent"
        model.updateSelectedText("She bought a new bag.")
        #expect(model.isResultStale)
        #expect(model.followUpDraft == "unsent")
        try assertResultCannotBeUsed(fixture)
        model.updateSelectedText("   ")
        model.regenerateCurrentAction()
        #expect(fixture.requests.isEmpty)
        model.updateSelectedText("She bought a new bag.")
        model.regenerateCurrentAction()
        try await waitUntil { model.status == "AI 完成" }
        #expect(model.canUseResult)
        #expect(model.saveCurrentPhrase() != nil)
        #expect(try fixture.phraseStore.load().map(\.sourceText) == ["She bought a new bag."])
        #expect(try fixture.historyStore.load().map(\.sourceText) == ["She bought a new bag."])
    }

    @Test
    func editingTypedInputCancelsTheOldRequestAndInvalidatesCompletedResults() async throws {
        let fixture = try WorkflowFixture()
        defer { fixture.cleanUp() }
        let model = fixture.model
        model.present(selection: nil, prefillsClipboard: false)
        model.inputText = "slow translation"
        model.submitInput()
        try await waitUntil { fixture.requests.count == 1 }
        model.inputText = "another draft"
        try await waitUntil { WorkflowURLProtocol.fixture.responsesCancelled == 1 }
        #expect(model.isResultStale)
        try assertResultCannotBeUsed(fixture)
        model.submitInput()
        try await waitUntil { model.status == "AI 完成" }
        #expect(model.canUseResult)
        model.inputText = "last draft"
        #expect(!model.canUseResult)
        #expect(model.saveCurrentPhrase() == nil)
        model.inputText = ""
        #expect(!model.showsResult)
        #expect(try fixture.historyStore.load().map(\.sourceText) == ["another draft"])
    }

    @Test
    func transportFailuresDoNotRetryOrLaunchGrammarSubrequests() async throws {
        let fixture = try WorkflowFixture()
        defer { fixture.cleanUp() }
        let model = fixture.model
        let cases = [
            ("http 401", "401"), ("http 403", "403"), ("http 429", "429"),
            ("http 503", "503"), ("offline", "断开"), ("timeout", "超时"), ("cancel", "取消")
        ]
        for action in ["translate", "grammar"] {
            for (text, reason) in cases {
                let count = fixture.requests.count
                model.present(selection: text, requestedActionID: action)
                #expect(model.isLoading)
                try assertResultCannotBeUsed(fixture)
                try await waitUntil { !model.isLoading }
                let issue = try #require(model.resultIssue)
                #expect((issue.title + issue.message).contains(reason))
                #expect(!issue.message.contains("secret-response-marker"))
                #expect(fixture.requests.count == count + 1)
                #expect(model.grammarResult == nil)
                try assertResultCannotBeUsed(fixture)
            }
        }
    }

    @Test
    func onlyInvalidModelJSONGetsOneRecoveryAttempt() async throws {
        let fixture = try WorkflowFixture()
        defer { fixture.cleanUp() }
        let model = fixture.model
        model.present(selection: "malformed forever", requestedActionID: "grammar")
        try await waitUntil { !model.isLoading }
        #expect(model.status == "格式错误")
        #expect(model.grammarResult == nil)
        #expect(fixture.requests.count == 2)
        try assertResultCannotBeUsed(fixture)
        model.present(selection: "empty schema", requestedActionID: "grammar")
        try await waitUntil { !model.isLoading }
        #expect(fixture.requests.count == 3)
        try assertResultCannotBeUsed(fixture)
        model.present(selection: "malformed once", requestedActionID: "translate")
        try await waitUntil { model.status == "AI 完成" }
        #expect(fixture.requests.count == 5)
        #expect(fixture.requests.last?.messages.last?.content.contains("Previous response") == true)
        #expect(try fixture.historyStore.load().map(\.sourceText) == ["malformed once"])
    }

    @Test
    func partialGrammarRemainsReadableButCannotBeCollectedAsComplete() async throws {
        let fixture = try WorkflowFixture()
        defer { fixture.cleanUp() }
        let model = fixture.model
        model.present(selection: "partial grammar", requestedActionID: "grammar")
        try await waitUntil { model.grammarResult != nil && model.isLoading }
        try assertResultCannotBeUsed(fixture)
        try await waitUntil { !model.isLoading }
        #expect(model.status == "语法补全失败")
        #expect(model.grammarResult != nil)
        #expect(model.resultIssue?.message.contains("429") == true)
        #expect(fixture.requests.count == 6)
        try assertResultCannotBeUsed(fixture)
    }

    @Test
    func changingServiceClearsGrammarCachesAndStopsEarlierRequests() async throws {
        let fixture = try WorkflowFixture()
        defer { fixture.cleanUp() }
        let model = fixture.model
        model.present(selection: "slow grammar", requestedActionID: "grammar")
        try await waitUntil { fixture.requests.count == 1 }
        model.aiServiceDidChange()
        try await Task.sleep(for: .milliseconds(550))
        #expect(fixture.requests.count == 1)
        #expect(model.resultIssue == .serviceChanged)
        try assertResultCannotBeUsed(fixture)
        model.present(selection: WorkflowFixture.sentence, requestedActionID: "grammar")
        try await waitUntil { model.status == "AI 完成" }
        #expect(fixture.requests.count == 7)
        #expect(!model.visibleLearningInsights.isEmpty)
        model.aiServiceDidChange()
        #expect(!model.canUseResult)
        #expect(model.visibleLearningInsights.isEmpty)
        #expect(model.grammarResult == nil)
        model.regenerateCurrentAction()
        try await waitUntil { model.status == "AI 完成" }
        #expect(fixture.requests.count == 13)
    }

    @Test
    func changingServiceCancelsFollowUpAndKeepsDraftWithoutPreviousTurns() async throws {
        let fixture = try WorkflowFixture()
        defer { fixture.cleanUp() }
        let model = fixture.model
        model.presentSnapshot(
            sourceText: WorkflowFixture.sentence, sourceAppName: "Fixture", sourceAction: .translate,
            resultSnapshot: WorkflowFixture.translation("old-context")
        )
        model.toggleFollowUpPane()
        model.submitFollowUp("first question")
        try await waitUntil { model.status == "追问完成" }
        model.submitFollowUp("slow-anchored")
        try await waitUntil { fixture.requests.count == 2 }
        model.followUpDraft = "unsent question"
        model.aiServiceDidChange()
        try await Task.sleep(for: .milliseconds(650))
        #expect(!model.isFollowUpLoading)
        #expect(model.followUpThread.isEmpty)
        #expect(model.followUpDraft == "unsent question")
        #expect(!model.canUseFollowUp)
        model.regenerateCurrentAction()
        try await waitUntil { model.status == "AI 完成" }
        #expect(model.followUpDraft == "unsent question")
        model.submitFollowUp()
        try await waitUntil { model.status == "追问完成" }
        let prompt = try #require(fixture.requests.last?.messages.last?.content)
        #expect(prompt.contains("unsent question"))
        #expect(!prompt.contains("first question"))
        #expect(!prompt.contains("old-context"))
    }

    private func assertResultCannotBeUsed(_ fixture: WorkflowFixture) throws {
        let model = fixture.model
        #expect(!model.canUseResult)
        #expect(!model.canUseFollowUp)
        #expect(!model.isAvailable(LingobarActionDescriptor(builtInAction: .collect)))
        fixture.pasteboard.clearContents()
        fixture.pasteboard.setString("private clipboard", forType: .string)
        model.copyResult()
        model.insertResult()
        #expect(fixture.pasteboard.string(forType: .string) == "private clipboard")
        #expect(model.saveCurrentPhrase() == nil)
        #expect(model.collectFragment(.init(title: "old", note: "旧结果", type: "短语")) == nil)
        model.saveCurrentHistorySnapshot()
        model.submitFollowUp("should not send")
        #expect(!model.isFollowUpLoading)
        #expect(try fixture.phraseStore.load().isEmpty)
        #expect(try fixture.historyStore.load().isEmpty)
    }

    @Test
    func followUp503RestoresDraftAndRetriesSameTurn() async throws {
        let fixture = try WorkflowFixture()
        defer { fixture.cleanUp() }
        let model = fixture.model
        model.presentSnapshot(
            sourceText: WorkflowFixture.sentence, sourceAppName: "QA fixture", sourceAction: .translate,
            resultSnapshot: WorkflowFixture.translation("snapshot-summary-marker")
        )
        model.toggleFollowUpPane()
        model.submitFollowUp("503-first")
        try await waitUntil { model.status == "追问失败" }
        try #require(model.followUpDraft == "503-first")
        #expect(model.followUpThread.last?.answer.contains("503") == true)
        model.submitFollowUp()
        try await waitUntil { model.status == "追问完成" }
        #expect(model.followUpThread.map(\.question) == ["503-first"])
        #expect(model.followUpThread.last?.isSuccessful == true)
    }

    @Test
    func switchingFollowUpScopeSendsOnlyTheCurrentConversation() async throws {
        let fixture = try WorkflowFixture()
        defer { fixture.cleanUp() }
        let model = fixture.model
        model.present(selection: WorkflowFixture.sentence, sourceAppName: "private-app-marker", requestedActionID: "translate")
        try await waitUntil { model.status == "AI 完成" }
        model.toggleFollowUpPane()
        model.submitFollowUp("anchored-first")
        try await waitUntil { model.status == "追问完成" }

        let anchored = try #require(fixture.requests.last?.messages.last?.content)
        #expect(anchored.contains(WorkflowFixture.sentence))
        #expect(anchored.contains("snapshot-summary-marker"))
        #expect(anchored.contains("snapshot-row-marker"))
        #expect(anchored.contains("anchored-first"))

        model.submitFollowUp("slow-anchored")
        try await waitUntil { fixture.requests.count == 3 }
        model.followUpDraft = "unsent-anchored-draft"
        model.toggleFollowUpContextAnchor()
        #expect(model.isFollowUpOpen)
        #expect(!model.isFollowUpContextAnchored)
        #expect(model.followUpDraft.isEmpty)
        #expect(model.followUpThread.isEmpty)
        #expect(!model.isFollowUpLoading)
        #expect(model.followUpSuggestions.isEmpty)
        #expect(model.followUpSendScope == "仅发送你输入的问题")

        model.closeFollowUp()
        model.toggleFollowUpPane()
        #expect(!model.isFollowUpContextAnchored)
        model.submitFollowUp("free-first")
        try await waitUntil { model.status == "追问完成" }
        let firstFree = try #require(fixture.requests.last)
        #expect(firstFree.messages.map(\.role) == ["system", "user"])
        #expect(firstFree.messages.last?.content == "free-first")
        checkFreeRequest(firstFree)

        model.submitFollowUp("free-second")
        try await waitUntil { model.status == "追问完成" }
        let secondFree = try #require(fixture.requests.last)
        let followUp = try #require(secondFree.messages.last?.content)
        #expect(followUp.contains("free-second"))
        #expect(followUp.contains("User: free-first"))
        #expect(followUp.contains("Lingobar: answer for free-first"))
        checkFreeRequest(secondFree)
        try await Task.sleep(for: .milliseconds(550))
        #expect(model.followUpThread.map(\.question) == ["free-first", "free-second"])

        model.toggleFollowUpContextAnchor()
        model.submitFollowUp("anchored-again")
        try await waitUntil { model.status == "追问完成" }
        let reanchored = try #require(fixture.requests.last?.messages.last?.content)
        #expect(reanchored.contains(WorkflowFixture.sentence))
        #expect(!reanchored.contains("free-first"))
        #expect(!reanchored.contains("anchored-first"))

        model.toggleFollowUpContextAnchor()
        model.submitFollowUp("new-free")
        try await waitUntil { model.status == "追问完成" }
        #expect(fixture.requests.last?.messages.last?.content == "new-free")
    }

    @Test
    func selectionTranslationAndExplicitGrammarHaveExpectedRequestCounts() async throws {
        let fixture = try WorkflowFixture()
        defer { fixture.cleanUp() }
        let model = fixture.model
        let translate = LingobarActionDescriptor(builtInAction: .translate)

        model.presentSelectionLauncher(selection: "steep")
        try await Task.sleep(for: .milliseconds(150))
        #expect(fixture.requests.isEmpty)
        model.openFromLauncher(translate)
        try await waitUntil { model.status == "AI 完成" }
        #expect(fixture.requests.count == 1)
        let wordRequest = try #require(fixture.requests.first)
        #expect(wordRequest.messages.last?.content == "steep")
        #expect(wordRequest.messages.first?.content.contains("English–Chinese dictionary") == true)
        #expect(model.result.rows.map(\.label) == ["释义", "词性"])

        model.presentSelectionLauncher(selection: WorkflowFixture.sentence)
        try await Task.sleep(for: .milliseconds(150))
        #expect(fixture.requests.count == 1)
        model.openFromLauncher(translate)
        try await waitUntil { model.status == "AI 完成" }
        #expect(fixture.requests.count == 2)
        let sentenceRequest = try #require(fixture.requests.last)
        #expect(sentenceRequest.messages.last?.content == WorkflowFixture.sentence)
        #expect(sentenceRequest.messages.first?.content.contains("通用: natural everyday translation") == true)
        #expect(model.grammarResult == nil)

        let grammar = LingobarActionDescriptor(builtInAction: .grammar)
        let shortcut = LingobarActionCatalog.keyEquivalent(for: grammar, in: model.actions)
        let keyboardAction = try #require(LingobarActionCatalog.matchingKeyboardShortcut(
            keyEquivalent: shortcut, command: true, descriptors: model.actions
        ))
        model.perform(keyboardAction)
        model.perform(grammar)
        try await waitUntil { model.status == "AI 完成" }
        #expect(model.grammarResult?.sourceSentence == WorkflowFixture.sentence)
        let grammarRequests = Array(fixture.requests.dropFirst(2))
        #expect(grammarRequests.count == 6)
        #expect(grammarRequests.filter { $0.messages.last?.content == WorkflowFixture.sentence }.count == 1)
        #expect(grammarRequests.filter { $0.messages.last?.content == "Return the requested JSON now." }.count == 5)
        #expect(!model.visibleLearningInsights.isEmpty)

        model.perform(.translate)
        model.perform(.grammar)
        #expect(fixture.requests.count == 8)
        model.presentSelectionLauncher(selection: WorkflowFixture.sentence)
        model.openFromLauncher(grammar)
        #expect(model.grammarResult?.sourceSentence == WorkflowFixture.sentence)
        #expect(!model.visibleLearningInsights.isEmpty)
        #expect(fixture.requests.count == 8)
    }

    @Test
    func lateTranslationDoesNotReplaceTheNewSelectionOrWriteHistory() async throws {
        let fixture = try WorkflowFixture()
        defer { fixture.cleanUp() }
        let model = fixture.model

        model.present(selection: "slow translation", requestedActionID: "translate")
        try await waitUntil { fixture.requests.count == 1 }
        model.presentSelectionLauncher(selection: "steep")
        try await waitUntil { WorkflowURLProtocol.fixture.responsesCancelled == 1 }
        try await Task.sleep(for: .milliseconds(500))
        #expect(WorkflowURLProtocol.fixture.responsesDelivered == 0)
        #expect(model.mode == .launcher)
        #expect(model.selectedText == "steep")
        #expect(!model.showsResult)
        #expect(model.status == "选择动作")
        #expect(try fixture.historyStore.load().isEmpty)

        model.openFromLauncher(LingobarActionDescriptor(builtInAction: .translate))
        try await waitUntil { model.status == "AI 完成" }
        #expect(fixture.requests.count == 2)
        #expect(try fixture.historyStore.load().map(\.sourceText) == ["steep"])
    }

    @Test
    func dismissingThePanelCancelsGrammarEvenAfterChangingTheSelection() async throws {
        let fixture = try WorkflowFixture()
        defer { fixture.cleanUp() }
        let model = fixture.model
        model.present(selection: "slow grammar", requestedActionID: "grammar")
        try await waitUntil { fixture.requests.count == 1 }
        model.presentSelectionLauncher(selection: "steep")
        #expect(!model.isLoading)
        model.cancelPendingRequests()
        try await Task.sleep(for: .milliseconds(850))
        #expect(fixture.requests.count == 1)
        #expect(WorkflowURLProtocol.fixture.responsesDelivered == 0)
        #expect(try fixture.historyStore.load().isEmpty)

        model.present(selection: "slow grammar", requestedActionID: "grammar")
        #expect(model.isLoading)
        try await waitUntil { fixture.requests.count == 2 }
        model.cancelPendingRequests()
        try await waitUntil { WorkflowURLProtocol.fixture.responsesCancelled == 2 }
    }

    @Test
    func deletingTruncatedHistoryCancelsLongSourceAndPreventsLateRestoration() async throws {
        let fixture = try WorkflowFixture()
        defer { fixture.cleanUp() }
        let model = fixture.model
        let source = "   slow grammar " + String(repeating: "Maya set aside twenty minutes. ", count: 85)
        model.present(selection: source, requestedActionID: "translate")
        try await waitUntil { model.status == "AI 完成" }
        let record = try #require(fixture.historyStore.load().first)
        #expect(record.sourceText.count == LingobarHistoryLimits.sourceTextLength)
        #expect(!model.discardLearningContent(matching: "slow grammar"))
        #expect(model.canUseResult)
        model.perform(.grammar)
        try await waitUntil { fixture.requests.count == 2 }
        try fixture.historyStore.delete(id: record.id)
        #expect(model.discardLearningContent(matching: record.sourceText))
        try await Task.sleep(for: .milliseconds(850))
        #expect(fixture.requests.count == 2)
        #expect(try fixture.historyStore.load().isEmpty)
        #expect(!model.canUseResult)
        #expect(model.selectedText.isEmpty)
    }

    @Test
    func lateGrammarCanBeReusedWithoutUpdatingAnUnrelatedSelection() async throws {
        let fixture = try WorkflowFixture()
        defer { fixture.cleanUp() }
        let model = fixture.model

        model.present(selection: WorkflowFixture.sentence, requestedActionID: "grammar")
        try await waitUntil { fixture.requests.count == 6 }
        model.presentSelectionLauncher(selection: "steep")
        model.openFromLauncher(LingobarActionDescriptor(builtInAction: .translate))
        try await waitUntil { model.status == "AI 完成" }
        try await waitUntil { WorkflowURLProtocol.fixture.responsesDelivered == 7 }
        #expect(model.selectedText == "steep")
        #expect(model.grammarResult == nil)
        #expect(model.visibleLearningInsights.isEmpty)
        #expect(try fixture.historyStore.load().map(\.sourceText) == ["steep"])

        model.presentSelectionLauncher(selection: WorkflowFixture.sentence)
        model.openFromLauncher(LingobarActionDescriptor(builtInAction: .grammar))
        try await waitUntil { model.status == "AI 完成" }
        #expect(model.grammarResult?.sourceSentence == WorkflowFixture.sentence)
        #expect(fixture.requests.count == 7)
    }

    @Test
    func fragmentAndTopSaveReflectDiskFailureAndRecoverWithoutDuplicates() throws {
        let fixture = try WorkflowFixture()
        defer { fixture.cleanUp() }
        let model = fixture.model
        model.presentSnapshot(
            sourceText: WorkflowFixture.sentence,
            sourceAppName: "Fixture",
            sourceAction: .translate,
            resultSnapshot: WorkflowFixture.translation("snapshot-summary-marker")
        )
        let fragment = LingobarCollectionFragment(
            title: "set aside", note: "留出", type: "短语", rows: [LingobarRow("释义", "留出")]
        )
        let saveAction = LingobarActionDescriptor(builtInAction: .collect)
        try Data().write(to: fixture.phraseDirectory)
        try Data().write(to: fixture.historyDirectory)

        #expect(model.collectFragment(fragment) == nil)
        #expect(model.status == "收藏失败")
        #expect(model.saveFailureMessage?.contains("重试") == true)
        #expect(model.recentCollectedPhraseID == nil)
        #expect(model.savedPhrases.isEmpty)
        #expect(try fixture.phraseStore.load().isEmpty)

        model.perform(.collect)
        #expect(model.status == "保存失败")
        #expect(model.saveFailureMessage?.contains("重试") == true)
        #expect(!model.isActionHighlighted(saveAction))
        #expect(try fixture.historyStore.load().isEmpty)

        try FileManager.default.removeItem(at: fixture.phraseDirectory)
        let savedID = try #require(model.collectFragment(fragment))
        #expect(model.collectFragment(fragment) == savedID)
        #expect(model.status == "已收藏")
        #expect(model.saveFailureMessage == nil)
        #expect(model.recentCollectedPhraseID == savedID)
        let reloaded = try PhraseStore(fileURL: fixture.phraseFile).load()
        #expect(reloaded.map(\.id) == [savedID])
        #expect(reloaded.first?.resultSnapshot?.rows == fragment.rows)

        try FileManager.default.removeItem(at: fixture.historyDirectory)
        model.perform(.collect)
        #expect(model.isActionHighlighted(saveAction))
        #expect(model.status == "已保存")
        #expect(model.saveFailureMessage == nil)
        model.perform(.collect)
        let history = try LingobarHistoryStore(fileURL: fixture.historyFile).load()
        #expect(history.count == 1)
        #expect(history.first?.isSaved == true)
    }

    private func checkFreeRequest(_ request: OpenAIChatRequest) {
        for message in request.messages {
            for excluded in [
                WorkflowFixture.sentence, "private-app-marker", "snapshot-title-marker",
                "snapshot-summary-marker", "snapshot-row-marker", "anchored-first", "slow-anchored",
                "unsent-anchored-draft", "Anchored context:", "Current action:", "Source text:", "Mode:"
            ] {
                #expect(!message.content.contains(excluded))
            }
        }
    }

    private func waitUntil(_ condition: () -> Bool) async throws {
        let clock = ContinuousClock()
        let deadline = clock.now + .seconds(4)
        while !condition(), clock.now < deadline {
            try await Task.sleep(for: .milliseconds(10))
        }
        try #require(condition())
    }
}

@MainActor
private final class WorkflowFixture {
    nonisolated static let sentence = "Maya set aside twenty minutes to read."

    let directory: URL
    var phraseDirectory: URL { directory.appending(path: "phrases") }
    var historyDirectory: URL { directory.appending(path: "history") }
    var phraseFile: URL { phraseDirectory.appending(path: "phrases.json") }
    var historyFile: URL { historyDirectory.appending(path: "history.json") }
    let session: URLSession
    let pasteboard = NSPasteboard.withUniqueName()
    let model: LingobarViewModel
    let phraseStore: PhraseStore
    let historyStore: LingobarHistoryStore
    var requests: [OpenAIChatRequest] { WorkflowURLProtocol.fixture.requests }

    init() throws {
        let directory = FileManager.default.temporaryDirectory.appending(path: UUID().uuidString)
        self.directory = directory
        try FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true)
        WorkflowURLProtocol.fixture.reset()
        let configuration = URLSessionConfiguration.ephemeral
        configuration.protocolClasses = [WorkflowURLProtocol.self]
        session = URLSession(configuration: configuration)
        let client = OpenAICompatibleClient(
            configuration: AIProviderConfiguration(
                apiToken: "fixture-token", baseURLString: "https://fixture.invalid/v1", model: "fixture-model"
            ),
            urlSession: session
        )
        phraseStore = PhraseStore(fileURL: directory.appending(path: "phrases/phrases.json"))
        historyStore = LingobarHistoryStore(fileURL: directory.appending(path: "history/history.json"))
        model = LingobarViewModel(
            store: phraseStore, historyStore: historyStore, pasteboard: pasteboard, makeAIClient: { client }
        )
    }

    func cleanUp() {
        session.invalidateAndCancel()
        pasteboard.releaseGlobally()
        try? FileManager.default.removeItem(at: directory)
    }

    static func translation(_ summary: String) -> LingobarResult {
        LingobarResult(
            title: "snapshot-title-marker", shortcut: "⌘1", summary: summary,
            rows: [LingobarRow("通用", "snapshot-row-marker")],
            sideTitle: "", chips: [], moreActionTitle: "", defaultCollectionTitle: "fixture"
        )
    }
}

private final class WorkflowRequestRecorder: @unchecked Sendable {
    private let lock = NSLock()
    private var recorded: [OpenAIChatRequest] = []
    private var delivered = 0
    private var cancelled = 0
    var requests: [OpenAIChatRequest] { lock.withLock { recorded } }
    var responsesDelivered: Int { lock.withLock { delivered } }
    var responsesCancelled: Int { lock.withLock { cancelled } }

    func reset() {
        lock.withLock {
            recorded.removeAll()
            delivered = 0
            cancelled = 0
        }
    }

    func record(_ request: OpenAIChatRequest) {
        lock.withLock { recorded.append(request) }
    }

    func recordDelivery() {
        lock.withLock { delivered += 1 }
    }

    func recordCancellation() {
        lock.withLock { cancelled += 1 }
    }
}

private final class WorkflowURLProtocol: URLProtocol, @unchecked Sendable {
    static let fixture = WorkflowRequestRecorder()
    private let lock = NSLock()
    private var stopped = false

    override class func canInit(with request: URLRequest) -> Bool { true }
    override class func canonicalRequest(for request: URLRequest) -> URLRequest { request }

    override func startLoading() {
        do {
            let requestData = try #require(body())
            let chat = try JSONDecoder().decode(OpenAIChatRequest.self, from: requestData)
            Self.fixture.record(chat)
            let system = try #require(chat.messages.first?.content)
            let user = try #require(chat.messages.last?.content)
            if let code = ["offline": URLError.notConnectedToInternet, "timeout": .timedOut, "cancel": .cancelled][user] {
                client?.urlProtocol(self, didFailWithError: URLError(code))
                return
            }
            let shouldFail = system.contains("follow-up chatbot") && user.contains("503-first")
                && Self.fixture.requests.filter { $0.messages.last?.content.contains("503-first") == true }.count == 1
            let requestedCode = user.hasPrefix("http ") ? Int(user.dropFirst(5)) : nil
            let sideFailure = system.contains("partial grammar") && system.contains("Return keys: collocations")
            let responseCode = requestedCode ?? (sideFailure ? 429 : (shouldFail ? 503 : 200))
            let (completion, delay) = completion(system: system, user: user)
            let responseData = try responseCode != 200 ? Data("secret-response-marker".utf8) : JSONSerialization.data(withJSONObject: [
                "choices": [["message": ["role": "assistant", "content": completion]]]
            ])
            let url = try #require(request.url)
            DispatchQueue.global().asyncAfter(deadline: .now() + delay) { [self] in
                guard !lock.withLock({ stopped }) else { return }
                let response = HTTPURLResponse(url: url, statusCode: responseCode, httpVersion: nil, headerFields: nil)!
                client?.urlProtocol(self, didReceive: response, cacheStoragePolicy: .notAllowed)
                client?.urlProtocol(self, didLoad: responseData)
                client?.urlProtocolDidFinishLoading(self)
                Self.fixture.recordDelivery()
            }
        } catch {
            client?.urlProtocol(self, didFailWithError: error)
        }
    }

    override func stopLoading() {
        lock.withLock { stopped = true }
        Self.fixture.recordCancellation()
    }

    private func body() -> Data? {
        if let body = request.httpBody { return body }
        guard let stream = request.httpBodyStream else { return nil }
        stream.open()
        defer { stream.close() }
        var data = Data()
        var buffer = [UInt8](repeating: 0, count: 4096)
        while true {
            let length = stream.read(&buffer, maxLength: buffer.count)
            guard length >= 0 else { return nil }
            guard length > 0 else { return data }
            data.append(contentsOf: buffer.prefix(length))
        }
    }

    private func completion(system: String, user: String) -> (String, TimeInterval) {
        if user.hasPrefix("malformed forever") || user == "malformed once" { return ("not JSON", 0) }
        if user == "empty schema" { return ("{}", 0) }
        if system.contains("follow-up chatbot") {
            let question = user.split(separator: "\n").first { $0 != "Follow-up question:" } ?? ""
            let answer = #"{"answer":"answer for \#(question)","key":null}"#
            return (answer, question == "slow-anchored" ? 0.6 : 0)
        }
        if system.contains("Analyze the user's English sentence") {
            let spine = #"{"sourceSentence":"\#(user)","chineseMeaning":"玛雅留出二十分钟读书。","chunks":[{"id":"a","role":"subject","text":"Maya","label":"主语","note":""},{"id":"b","role":"predicate","text":"set aside","label":"谓语","note":""}]}"#
            return (spine, user.trimmingCharacters(in: .whitespacesAndNewlines).hasPrefix("slow grammar") ? 0.45 : 0.05)
        }
        if system.contains("canonical parse") {
            if system.contains("Return keys: collocations") {
                return (#"{"phrases":[{"en":"set aside","zh":"留出"}]}"#, 0.3)
            }
            return ("{}", 0.3)
        }
        if system.contains("English–Chinese dictionary") {
            return (#"{"title":"翻译","summary":"陡峭的","rows":[{"label":"释义","value":"陡峭的"},{"label":"词性","value":"形容词"}],"defaultCollectionItem":{"title":"steep","note":"陡峭的","type":"英文"}}"#, 0)
        }
        return (
            #"{"title":"snapshot-title-marker","summary":"snapshot-summary-marker","rows":[{"label":"通用","value":"snapshot-row-marker"}],"defaultCollectionItem":{"title":"fixture","note":"fixture","type":"文本"}}"#,
            user == "slow translation" ? 0.45 : 0
        )
    }
}
