import Foundation
import LingobarCore
import Observation

@MainActor
@Observable
final class ReviewModel {
    enum Phase {
        case queue
        case practice
        case completed
    }

    private(set) var snapshot = ReviewSnapshot.empty
    private(set) var phase: Phase = .queue
    private(set) var isRevealed = false
    private(set) var contextIndex: Int?
    private(set) var practiceEvents: [ReviewEvent] = []
    private(set) var errorMessage: String?

    private var remainingAttempts: [ReviewAttempt] = []
    @ObservationIgnored private var retryAction: (() -> Void)?
    private let store: ReviewStore
    private let now: () -> Date
    private let calendar: () -> Calendar

    init(
        store: ReviewStore = .defaultStore(),
        now: @escaping () -> Date = { Date() },
        calendar: @escaping () -> Calendar = { .autoupdatingCurrent }
    ) {
        self.store = store
        self.now = now
        self.calendar = calendar
        reload()
    }

    var cards: [ReviewCard] { snapshot.cards }
    var events: [ReviewEvent] { snapshot.events }
    var dueCount: Int { snapshot.dueCards(at: now(), calendar: calendar()).count }
    var currentCard: ReviewCard? {
        guard let attempt = remainingAttempts.first else { return nil }
        return cards.first { $0.attempt == attempt }
    }
    var totalInPractice: Int { remainingAttempts.count + practiceEvents.count }
    var sessionPosition: Int { practiceEvents.count + 1 }
    var selectedContext: ReviewContext? {
        guard let contextIndex,
              let material = currentCard?.material,
              material.contexts.indices.contains(contextIndex) else { return nil }
        return material.contexts[contextIndex]
    }

    func isDue(_ card: ReviewCard) -> Bool {
        !card.isPaused && card.dueDay <= ReviewDay(containing: now(), calendar: calendar())
    }

    @discardableResult
    func reload() -> Bool {
        do {
            snapshot = try store.load()
            reconcilePractice()
            clearError()
            return true
        } catch {
            report("读取复习队列失败。") { [weak self] in self?.reload() }
            return false
        }
    }

    @discardableResult
    func enqueue(_ material: ReviewMaterial) -> Bool {
        perform("加入复习失败。") { [weak self] in self?.enqueue(material) } operation: {
            try store.enqueue(material, at: now(), calendar: calendar())
        }
    }

    @discardableResult
    func setPaused(_ paused: Bool, for cardID: UUID) -> Bool {
        perform(paused ? "暂停复习失败。" : "恢复复习失败。") { [weak self] in
            self?.setPaused(paused, for: cardID)
        } operation: {
            try store.setPaused(paused, for: cardID)
        }
    }

    @discardableResult
    func remove(_ cardID: UUID) -> Bool {
        perform("从队列移除失败。") { [weak self] in self?.remove(cardID) } operation: {
            try store.remove(cardID)
        }
    }

    @discardableResult
    func purge(source: ReviewSourceKey) -> Bool {
        purge(sources: [source])
    }

    @discardableResult
    func purge(sources: Set<ReviewSourceKey>) -> Bool {
        perform("清除关联复习资料失败。") { [weak self] in self?.purge(sources: sources) } operation: {
            try store.purge(sources: sources)
        }
    }

    @discardableResult
    func purge(expressionKey: String) -> Bool {
        perform("清除关联复习资料失败。") { [weak self] in self?.purge(expressionKey: expressionKey) } operation: {
            try store.purge(expressionKey: expressionKey)
        }
    }

    @discardableResult
    func clear() -> Bool {
        perform("清空复习资料失败。") { [weak self] in self?.clear() } operation: {
            try store.clear()
        }
    }

    func startPractice() {
        startSession()
    }

    func startSession() {
        guard phase != .practice, reload() else { return }
        let due = snapshot.dueCards(at: now(), calendar: calendar())
        guard !due.isEmpty else { return }
        practiceEvents.removeAll()
        remainingAttempts = due.prefix(ReviewSchedule.sessionLimit).map(\.attempt)
        resetPrompt()
        phase = .practice
    }

    func endPractice() {
        remainingAttempts.removeAll()
        practiceEvents.removeAll()
        resetPrompt()
        phase = .queue
        clearError()
    }

    func chooseContext(_ index: Int?) {
        guard let material = currentCard?.material,
              index.map(material.contexts.indices.contains) ?? true else { return }
        contextIndex = index
    }

    func reveal() {
        guard phase == .practice, currentCard != nil else { return }
        isRevealed = true
    }

    @discardableResult
    func score(_ rating: ReviewRating, for attempt: ReviewAttempt) -> Bool {
        guard phase == .practice, isRevealed, currentCard?.attempt == attempt else { return false }
        do {
            let result = try store.score(attempt, rating: rating, at: now(), calendar: calendar())
            snapshot = result.snapshot
            practiceEvents.append(result.event)
            remainingAttempts.removeFirst()
            reconcilePractice()
            resetPrompt()
            clearError()
            return true
        } catch ReviewStoreError.staleAttempt {
            if reload() {
                errorMessage = "这张卡已变更，请继续复习。"
            }
            return false
        } catch {
            report("保存评分失败，本次评分还未记录。") { [weak self] in self?.score(rating, for: attempt) }
            return false
        }
    }

    private func perform(
        _ message: String,
        retry: @escaping () -> Void,
        operation: () throws -> ReviewSnapshot
    ) -> Bool {
        do {
            snapshot = try operation()
            reconcilePractice()
            clearError()
            return true
        } catch {
            report(message, retry: retry)
            return false
        }
    }

    func retry() { retryAction?() }
    var canRetry: Bool { retryAction != nil }

    func clearError() {
        retryAction = nil
        errorMessage = nil
    }

    private func report(_ message: String, retry: @escaping () -> Void) {
        errorMessage = message
        retryAction = retry
    }

    private func reconcilePractice() {
        let existingEvents = Set(events.map(\.id))
        practiceEvents.removeAll { !existingEvents.contains($0.id) }
        if phase == .completed && practiceEvents.isEmpty { phase = .queue }
        guard phase == .practice else { return }
        let previousAttempt = remainingAttempts.first
        let availableAttempts = Set(cards.filter { !$0.isPaused }.map(\.attempt))
        remainingAttempts.removeAll { !availableAttempts.contains($0) }
        if remainingAttempts.first != previousAttempt { resetPrompt() }
        if remainingAttempts.isEmpty { phase = practiceEvents.isEmpty ? .queue : .completed }
    }

    private func resetPrompt() {
        isRevealed = false
        contextIndex = nil
    }
}

extension ReviewMaterial {
    init(collectionItem item: LingobarHubLibraryItem, contexts: [ReviewContext] = []) {
        let snapshot = item.resultSnapshot
        let key = Self.normalizedExpressionKey(item.title)
        let collocation = snapshot?.learningInsights.collocations.first { Self.normalizedExpressionKey($0.phrase) == key }
        let phrase = snapshot?.learningInsights.phrases.first { Self.normalizedExpressionKey($0.en) == key }
        let snapshotItem = snapshot?.defaultCollectionItem
        let snapshotNote = snapshotItem.flatMap { Self.normalizedExpressionKey($0.title) == key ? $0.note : nil }
        let note = [item.note, snapshotNote, collocation?.zh, phrase?.zh]
            .compactMap { $0 }
            .first { !Self.normalizedExpressionKey($0).isEmpty && Self.normalizedExpressionKey($0) != key }
        let source = ReviewSourceKey(kind: .collection, id: item.id)
        var availableContexts = contexts
        if let collocation {
            availableContexts.append(ReviewContext(sentence: collocation.example, sources: [source]))
        }
        if item.action == .examples, let snapshot {
            availableContexts += ([snapshot.summary] + snapshot.rows.map(\.value)).map {
                ReviewContext(sentence: $0, sources: [source])
            }
        }
        self.init(
            source: source,
            expression: item.title,
            originalSentence: Self.normalizedExpressionKey(item.sourceText) == key ? "" : item.sourceText,
            meaning: note ?? "",
            contexts: availableContexts
        )
    }
}
