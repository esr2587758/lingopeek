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
    // A practice preference only. Switching the exercise never spends an attempt.
    var recallStyle: RecallStyle = .read {
        didSet { if oldValue != recallStyle { practiceDraft = "" } }
    }
    // Optional private scratch space. It never enters snapshots, logs or model requests.
    var practiceDraft = ""
    private(set) var contextIndex: Int?
    private(set) var practiceEvents: [ReviewEvent] = []
    private(set) var errorMessage: String?

    private var remainingAttempts: [ReviewAttempt] = []
    private var liveContexts: [String: [ReviewContext]] = [:]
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
    var nextDueDay: ReviewDay? { cards.lazy.filter { !$0.isPaused }.map(\.dueDay).min() }
    var currentCard: ReviewCard? {
        guard let attempt = remainingAttempts.first else { return nil }
        guard let card = cards.first(where: { $0.attempt == attempt }) else { return nil }
        return card.includingLiveContexts(liveContexts[CorpusExpression.familyKey(for: card.material.expressionKey)] ?? [])
    }

    func updateContexts(_ contexts: [String: [ReviewContext]]) {
        let previous = selectedContext
        liveContexts = contexts
        if previous != selectedContext { resetPrompt() }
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

    func correctCollectionItem(_ phrase: SavedPhrase, collection: [SavedPhrase]) throws {
        snapshot = try store.correctCollectionItem(phrase, collection: collection)
        reconcilePractice()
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
        guard phase == .practice, !isRevealed, let material = currentCard?.material,
              index.map(material.contexts.indices.contains) ?? true else { return }
        if contextIndex != index { practiceDraft = "" }
        contextIndex = index
    }

    func nextContext() {
        guard let contexts = currentCard?.material.contexts, !contexts.isEmpty else { return }
        let next = (contextIndex ?? -1) + 1
        chooseContext(contexts.indices.contains(next) ? next : nil)
    }

    var contextPosition: Int { contextIndex.map { $0 + 2 } ?? 1 }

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
        let today = ReviewDay(containing: now(), calendar: calendar())
        let availableAttempts = Set(cards.lazy.filter { !$0.isPaused && $0.dueDay <= today }.map(\.attempt))
        remainingAttempts.removeAll { !availableAttempts.contains($0) }
        if remainingAttempts.first != previousAttempt { resetPrompt() }
        if remainingAttempts.isEmpty { phase = practiceEvents.isEmpty ? .queue : .completed }
    }

    private func resetPrompt() {
        isRevealed = false
        practiceDraft = ""
        contextIndex = nil
    }
}

extension ReviewCard {
    func nextReviewLabel(for rating: ReviewRating) -> String {
        let days = ReviewSchedule.intervalDays(previous: intervalDays, rating: rating)
        return days == 1 ? "明天" : "\(days) 天后"
    }
}

/// A single saved context supplies both sides. An alternate sentence must never
/// borrow a different sense of the expression from the original sentence.
struct ReviewPrompt {
    enum Kind { case inContext, meaning, fillGap, selfPractice }
    let kind: Kind
    let expression: String
    let sentence: String
    let meaning: String
    let passage: HighlightedExpression
    let cue: AttributedString
    let isExcerpt: Bool
    let isPersonalNote: Bool
    var answerTitle: String {
        if isPersonalNote { return "我的笔记" }
        return kind == .inContext ? "本句中的意思" : "复习表达"
    }
    var spellingHint: String? {
        guard kind == .fillGap else { return nil }
        let words = passage.firstOccurrence.flatMap { passage.sentence[$0].lowercased().split(whereSeparator: \.isWhitespace) }
        guard (1...6).contains(words.count), words.allSatisfy({ $0.count > 1 }) else { return nil }
        let initials = words.compactMap(\.first).map(String.init).joined(separator: "、")
        return "提示 · \(words.count) 个词，首字母是 \(initials)"
    }

    init(material: ReviewMaterial, context: ReviewContext?, collection: [LingobarHubLibraryItem] = []) {
        expression = material.expression
        let source = context?.sentence ?? material.originalSentence
        let note = context?.meaning ?? material.meaning
        let key = ReviewMaterial.normalizedExpressionKey(expression)
        let sourceKey = ReviewMaterial.normalizedExpressionKey(source)
        sentence = sourceKey == key ? "" : source
        meaning = CorpusExpression.studyMeaning(note, for: expression) ?? ""
        // Use the selected sentence's own sources. A card may mix a lesson
        // and the learner's notes, even when the expression is identical.
        let sources = context?.sources ?? [material.source] + material.dependencies
        isPersonalNote = !meaning.isEmpty && sources.contains { source in
            source.kind == .collection && collection.contains {
                $0.id == source.id && $0.isManualEntry && $0.note.trimmingCharacters(in: .whitespacesAndNewlines) == note
            }
        }

        // Bilingual snippets and notes embedded in the source would give the answer away.
        let compact = sentence.split(whereSeparator: \.isWhitespace).joined(separator: " ")
        let excerpt = Self.focusedText(compact, expression: expression)
        isExcerpt = excerpt != compact
        passage = HighlightedExpression(excerpt, expression: expression)
        if !passage.matches.isEmpty,
           sentence.range(of: #"\p{Han}"#, options: .regularExpression) == nil,
           meaning.isEmpty || !sourceKey.contains(ReviewMaterial.normalizedExpressionKey(meaning)) {
            kind = meaning.isEmpty ? .fillGap : .inContext
            cue = meaning.isEmpty ? AttributedString(passage.withBlanks) : passage.attributed
        } else {
            kind = meaning.isEmpty ? .selfPractice : .meaning
            cue = AttributedString(expression)
        }
    }

    private static func focusedText(_ text: String, expression: String) -> String {
        guard text.count > 230 else { return text }
        let occurrence = HighlightedExpression(text, expression: expression).firstOccurrence
        guard let start = occurrence.first?.lowerBound, let end = occurrence.last?.upperBound else {
            return String(text.prefix(200)) + "…"
        }
        let match = start..<end
        // Prefer one complete sentence over arbitrarily cutting through a paragraph.
        var sentence: String?
        text.enumerateSubstrings(in: text.startIndex..., options: .bySentences) { part, range, _, stop in
            if range.contains(match.lowerBound), match.upperBound <= range.upperBound {
                sentence = part?.trimmingCharacters(in: .whitespacesAndNewlines)
                stop = true
            }
        }
        if let sentence, sentence.count <= 230 { return sentence }
        let before = text[..<match.lowerBound].suffix(80)
        let after = text[match.upperBound...].prefix(100)
        let prefix = before.startIndex == text.startIndex ? String(before)
            : "…" + String(before.drop(while: { !$0.isWhitespace }))
        let suffix = after.endIndex == text.endIndex ? String(after)
            : String(after[..<(after.lastIndex(where: \.isWhitespace) ?? after.startIndex)]) + "…"
        return prefix + String(text[match]) + suffix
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
            .lazy.compactMap { CorpusExpression.studyMeaning($0, for: item.title) }
            .first
        let source = ReviewSourceKey(kind: .collection, id: item.id)
        var availableContexts = contexts
        if let collocation {
            availableContexts.append(ReviewContext(sentence: collocation.example, sources: [source]))
        }
        if item.action == .examples, let snapshot {
            availableContexts += ([snapshot.summary] + snapshot.rows.map(\.value))
                .filter { !HighlightedExpression($0, expression: item.title).matches.isEmpty }
                .map { ReviewContext(sentence: $0, sources: [source]) }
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
