import Combine
import Foundation
import LingobarCore
import SwiftUI

enum RecallStyle: String, CaseIterable, Identifiable {
    case read = "读原句"
    case gap = "填空"
    case produce = "中译英"
    var id: Self { self }

    static func available(for prompt: ReviewPrompt) -> [Self] {
        var options: [Self] = [.read]
        if prompt.kind == .inContext { options.append(.gap) }
        if prompt.meaning.range(of: #"\p{Han}"#, options: .regularExpression) != nil,
           ExpressionMatcher.ranges(in: prompt.meaning, expression: prompt.expression).isEmpty {
            options.append(.produce)
        }
        return options
    }

    func cue(for prompt: ReviewPrompt) -> AttributedString {
        switch self {
        case .read: prompt.cue
        case .gap: AttributedString(prompt.passage.withBlanks)
        case .produce: AttributedString(prompt.meaning)
        }
    }
}

struct ReviewView: View {
    let model: ReviewModel
    var collection: [LingobarHubLibraryItem] = []
    var onBrowseMaterials: (() -> Void)? = nil
    var browseTitle = "去找表达"
    var browseHint = "在「语料」或「收藏」里点「加入复习」，就能在这里练习。"
    var onReturnHome: (() -> Void)? = nil
    @State private var cardToRemove: ReviewCard?
    @FocusState private var writingAnswer: Bool

    var body: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: 18) {
                switch model.phase {
                case .queue: queue
                case .practice: practice
                case .completed: completed
                }
            }
            .frame(maxWidth: 680, alignment: .leading)
            .padding(26)
            .frame(maxWidth: .infinity)
        }
        .id(model.currentCard?.attempt)
        .onReceive(NotificationCenter.default.publisher(for: .NSCalendarDayChanged).receive(on: DispatchQueue.main)) { _ in
            if model.errorMessage == nil { model.reload() }
        }
        .onReceive(NotificationCenter.default.publisher(for: .NSSystemTimeZoneDidChange).receive(on: DispatchQueue.main)) { _ in
            if model.errorMessage == nil { model.reload() }
        }
        .confirmationDialog(
            "移出复习队列？",
            isPresented: Binding(
                get: { cardToRemove != nil },
                set: { if !$0 { cardToRemove = nil } }
            ),
            titleVisibility: .visible,
            presenting: cardToRemove
        ) { card in
            Button("移除", role: .destructive) { model.remove(card.id) }
        } message: { _ in
            Text("已记录的自评仍会显示在学习首页。")
        }
        .accessibilityIdentifier("review.view")
    }

    private var queue: some View {
        VStack(alignment: .leading, spacing: 18) {
            VStack(alignment: .leading, spacing: 6) {
                Text("复习")
                    .font(.system(size: 27, weight: .semibold))
                    .accessibilityAddTraits(.isHeader)
                Text("先回忆，再看答案。根据你的自评安排下次复习。")
                    .foregroundStyle(HubColor.secondaryText)
            }

            if let message = model.errorMessage {
                ReviewErrorNotice(model: model, message: message)
            }

            if model.cards.isEmpty {
                if model.errorMessage == nil {
                    VStack(alignment: .leading, spacing: 12) {
                        Text("先挑一个想记住的表达")
                            .font(.title3.weight(.semibold))
                        Text(browseHint)
                            .foregroundStyle(HubColor.secondaryText)
                        if let onBrowseMaterials {
                            Button(browseTitle, action: onBrowseMaterials)
                                .buttonStyle(.borderedProminent)
                                .controlSize(.large)
                                .accessibilityIdentifier("review.browseMaterials")
                        }
                    }
                    .reviewPanel()
                }
            } else {
                let due = model.dueCount
                if due > 0 {
                    HStack(spacing: 16) {
                        VStack(alignment: .leading, spacing: 6) {
                            Text("今天待复习 \(due) 张")
                                .font(.title2.weight(.semibold))
                                .monospacedDigit()
                                .accessibilityIdentifier("review.due-count")
                            Text("这一组练 \(min(ReviewSchedule.sessionLimit, due)) 张，随时可以结束。")
                                .foregroundStyle(HubColor.secondaryText)
                        }
                        Spacer()
                        startButton("开始复习")
                    }
                    .reviewPanel()
                } else if let next = model.nextDueDay {
                    Label("下次复习 · \(dateText(next))", systemImage: "calendar")
                        .font(.headline)
                        .reviewPanel()
                } else {
                    Label("所有卡片都已暂停。点「恢复」可按原计划继续。", systemImage: "pause.circle")
                        .foregroundStyle(HubColor.secondaryText)
                        .reviewPanel()
                }
                queueList
            }
        }
    }

    private var queueList: some View {
        VStack(alignment: .leading, spacing: 8) {
            Text("复习卡片")
                .font(.headline)
                .accessibilityAddTraits(.isHeader)
            let ranked = model.cards.sorted {
                if $0.isPaused != $1.isPaused { return !$0.isPaused }
                if $0.dueDay != $1.dueDay { return $0.dueDay < $1.dueDay }
                return $0.enqueuedAt < $1.enqueuedAt
            }
            LazyVStack(alignment: .leading, spacing: 0) {
                ForEach(ranked) { card in
                    queueRow(card)
                    if card.id != ranked.last?.id { Divider() }
                }
            }
            .padding(.horizontal, 15)
            .reviewPanelBackground()
        }
    }

    private func queueRow(_ card: ReviewCard) -> some View {
        HStack(spacing: 12) {
            VStack(alignment: .leading, spacing: 5) {
                Text(card.material.expression)
                    .font(.body.weight(.medium))
                    .lineLimit(2)
                Text(queueStatus(card))
                    .font(.caption)
                    .foregroundStyle(.secondary)
            }
            Spacer()
            Button(card.isPaused ? "恢复" : "暂停") {
                model.setPaused(!card.isPaused, for: card.id)
            }
            .accessibilityIdentifier("review.pause-toggle")
            Button("移除") { cardToRemove = card }
                .accessibilityIdentifier("review.remove")
        }
        .padding(.vertical, 10)
    }

    private func queueStatus(_ card: ReviewCard) -> String {
        if card.isPaused { return "已暂停" }
        if model.isDue(card) { return "今天待复习" }
        return "下次复习 \(dateText(card.dueDay))"
    }

    @ViewBuilder
    private var practice: some View {
        if let card = model.currentCard {
            let prompt = ReviewPrompt(material: card.material, context: model.selectedContext, collection: collection)
            let options = RecallStyle.available(for: prompt)
            let style = options.contains(model.recallStyle) ? model.recallStyle : .read
            HStack {
                Text("短练习")
                    .font(.title.weight(.semibold))
                    .accessibilityAddTraits(.isHeader)
                Spacer()
                if !model.isRevealed, options.count > 1 {
                    Picker("回忆方式", selection: Binding(
                        get: { style }, set: { model.recallStyle = $0 }
                    )) {
                        ForEach(options) { option in
                            Text(option == .read && prompt.kind == .meaning ? "看英文" : option.rawValue)
                                .tag(option)
                        }
                    }
                    .pickerStyle(.segmented)
                    .labelsHidden()
                    .frame(width: options.count == 3 ? 218 : 150)
                    .accessibilityIdentifier("review.style")
                }
                Button("结束练习") { model.endPractice() }
                    .keyboardShortcut(".", modifiers: .command)
                    .help("结束练习（⌘.）")
            }
            ProgressView(value: Double(model.practiceEvents.count), total: Double(model.totalInPractice)) {
                Text("第 \(model.sessionPosition) 张 · 共 \(model.totalInPractice) 张")
                    .monospacedDigit()
                    .foregroundStyle(HubColor.secondaryText)
            }
            .tint(HubColor.accent)
            if let message = model.errorMessage {
                ReviewErrorNotice(model: model, message: message)
            }
            if model.isRevealed {
                answerPanel(prompt, style: style)
                ratingPanel(card)
            } else {
                recallPanel(prompt, style: style, contextCount: card.material.contexts.count)
            }
            if let event = model.practiceEvents.last {
                Label("上一张 · \(dateText(event.nextDueDay)) 再复习", systemImage: "calendar")
                    .font(.callout)
                    .foregroundStyle(HubColor.secondaryText)
            }
        }
    }

    private func recallPanel(_ prompt: ReviewPrompt, style: RecallStyle, contextCount: Int) -> some View {
        VStack(alignment: .leading, spacing: 18) {
            HStack {
                Text(question(for: prompt, style: style))
                    .font(.headline)
                    .foregroundStyle(HubColor.secondaryText)
                    .fixedSize(horizontal: false, vertical: true)
                    .accessibilityAddTraits(.isHeader)
                Spacer()
                if contextCount > 0 {
                    Button {
                        model.nextContext()
                    } label: {
                        HStack(spacing: 6) {
                            Label("换一句", systemImage: "arrow.triangle.2.circlepath")
                            Text("\(model.contextPosition) / \(contextCount + 1)")
                                .monospacedDigit()
                        }
                    }
                    .fixedSize()
                    .help("切换已保存的原句，仍然只复习这张卡片。")
                    .accessibilityIdentifier("review.context")
                }
            }
            Text(style.cue(for: prompt))
                .font(.system(size: 23, weight: .medium, design: style == .produce ? .default : .serif))
                .lineSpacing(4)
                .fixedSize(horizontal: false, vertical: true)
                .accessibilityIdentifier("review.cue")
            if prompt.kind == .selfPractice {
                Text("没有保存释义，请按自己的熟悉程度自评。")
                    .font(.callout)
                    .foregroundStyle(HubColor.secondaryText)
            } else if let hint = prompt.spellingHint {
                Text(hint)
                    .font(.callout)
                    .foregroundStyle(HubColor.secondaryText)
            }
            if style != .read {
                if style == .gap && RecallStyle.available(for: prompt).contains(.produce) {
                    Text("提示 · " + prompt.meaning)
                        .foregroundStyle(HubColor.secondaryText)
                        .fixedSize(horizontal: false, vertical: true)
                }
                TextField(
                    style == .gap ? "试着填入缺少的部分，或直接口答" : "试着用这个表达造句，或直接口答",
                    text: Binding(get: { model.practiceDraft }, set: { model.practiceDraft = String($0.prefix(500)) }),
                    axis: .vertical
                )
                .textFieldStyle(.roundedBorder)
                .controlSize(.large)
                .font(.system(size: 15))
                .lineLimit(1...3)
                .focused($writingAnswer)
                .accessibilityLabel(style == .gap ? "填入缺少的部分" : "用英语造句")
                .accessibilityIdentifier("review.write")
            }
            HStack(spacing: 12) {
                Button {
                    writingAnswer = false
                    model.reveal()
                } label: {
                    HStack(spacing: 10) {
                        Text(prompt.kind == .selfPractice ? "开始自评" : "揭晓答案")
                        Text(writingAnswer ? "⌘↩" : "空格").font(.caption).opacity(0.8)
                    }
                }
                .buttonStyle(.borderedProminent)
                .controlSize(.large)
                .keyboardShortcut(writingAnswer ? .return : .space, modifiers: writingAnswer ? .command : [])
                .accessibilityIdentifier("review.reveal")
                if style != .read {
                    Text("只供本次对照，不保存、不发送")
                        .font(.caption)
                        .foregroundStyle(HubColor.secondaryText)
                }
            }
        }
        .reviewPanel()
    }

    private func question(for prompt: ReviewPrompt, style: RecallStyle) -> String {
        if style == .gap { return "补全原句，注意时态和代词的位置。" }
        if style == .produce { return "想起对应的英语表达，再用它说一句话。" }
        return switch prompt.kind {
        case .inContext: "「\(prompt.expression)」在这里是什么意思？"
        case .meaning: "这个表达是什么意思？"
        case .fillGap: "回想你保存的表达，补全原句。"
        case .selfPractice: "试着用这个表达说一句话。"
        }
    }

    private func answerPanel(_ prompt: ReviewPrompt, style: RecallStyle) -> some View {
        VStack(alignment: .leading, spacing: 12) {
            HStack {
                Text(style == .read ? prompt.answerTitle : (prompt.isPersonalNote ? "我的笔记 · 参考表达" : "参考表达"))
                    .font(.callout.weight(.semibold))
                    .foregroundStyle(HubColor.secondaryText)
                    .accessibilityAddTraits(.isHeader)
                Spacer()
                if !prompt.isExcerpt {
                    SentenceAudioButton(text: prompt.sentence.isEmpty ? prompt.expression : prompt.sentence)
                }
            }
            Text(style == .read && prompt.kind == .inContext ? prompt.meaning : prompt.expression)
                .font(.title2.weight(.semibold))
                .fixedSize(horizontal: false, vertical: true)
                .textSelection(.enabled)
            if prompt.kind == .meaning || (style != .read && !prompt.meaning.isEmpty) {
                Text(prompt.meaning)
                    .font(.title3)
                    .fixedSize(horizontal: false, vertical: true)
                    .textSelection(.enabled)
            }
            if style != .read, !model.practiceDraft.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty {
                Divider()
                Text(style == .gap ? "我的填空" : "我的造句")
                    .font(.callout.weight(.semibold))
                    .foregroundStyle(HubColor.secondaryText)
                Text(HighlightedExpression(model.practiceDraft, expression: prompt.expression).attributed)
                    .font(.system(size: 17))
                    .fixedSize(horizontal: false, vertical: true)
                    .textSelection(.enabled)
            }
            if prompt.sentence.isEmpty {
                Text(prompt.meaning.isEmpty ? "这张卡只保存了表达。你能用它独立造句吗？" : "这张卡没有保存原句。")
                    .font(.callout)
                    .foregroundStyle(HubColor.secondaryText)
            } else {
                Divider()
                Text(prompt.passage.attributed)
                    .font(.system(size: 18, design: .serif))
                    .lineSpacing(3)
                    .fixedSize(horizontal: false, vertical: true)
                    .textSelection(.enabled)
                if prompt.isExcerpt {
                    DisclosureGroup("查看完整原文") {
                        Text(prompt.sentence)
                            .textSelection(.enabled)
                            .frame(maxWidth: .infinity, alignment: .leading)
                    }
                }
                if prompt.meaning.isEmpty {
                    Text("这条语境没有保存释义。")
                        .font(.callout)
                        .foregroundStyle(HubColor.secondaryText)
                }
            }
        }
        .reviewPanel()
        .accessibilityIdentifier("review.answer")
    }

    private func ratingPanel(_ card: ReviewCard) -> some View {
        VStack(alignment: .leading, spacing: 10) {
            HStack {
                Text("回忆得怎么样？")
                    .font(.headline)
                    .accessibilityAddTraits(.isHeader)
                Spacer()
                Text("快捷键 1–4")
                    .font(.callout)
                    .foregroundStyle(HubColor.secondaryText)
            }
            HStack(spacing: 8) {
                ratingButton("忘了", key: "1", rating: .forgot, card: card)
                ratingButton("模糊", key: "2", rating: .vague, card: card)
                ratingButton("记得", key: "3", rating: .remembered, card: card)
                ratingButton("熟练", key: "4", rating: .fluent, card: card)
            }
        }
    }

    private func ratingButton(_ title: String, key: KeyEquivalent, rating: ReviewRating, card: ReviewCard) -> some View {
        let interval = card.nextReviewLabel(for: rating)
        return Button {
            model.score(rating, for: card.attempt)
        } label: {
            VStack(spacing: 5) {
                HStack(spacing: 7) {
                    Text(title)
                        .font(.body.weight(.semibold))
                    Text(String(key.character))
                        .font(.caption.monospacedDigit())
                        .foregroundStyle(HubColor.secondaryText)
                        .frame(width: 18, height: 17)
                        .background(HubColor.chip, in: RoundedRectangle(cornerRadius: 4))
                }
                Text("\(interval)复习")
                    .font(.callout.monospacedDigit())
                    .foregroundStyle(HubColor.secondaryText)
            }
            .frame(maxWidth: .infinity)
            .padding(.vertical, 5)
        }
        .buttonStyle(.bordered)
        .buttonBorderShape(.roundedRectangle(radius: 9))
        .controlSize(.large)
        .keyboardShortcut(key, modifiers: [])
        .accessibilityLabel("\(title)，\(interval)复习")
        .accessibilityHint("快捷键 \(String(key.character))")
        .accessibilityIdentifier("review.rate.\(rating.rawValue)")
    }

    private var completed: some View {
        VStack(alignment: .leading, spacing: 16) {
            Image(systemName: "checkmark.circle.fill")
                .font(.system(size: 26, weight: .medium))
                .foregroundStyle(HubColor.ok)
                .accessibilityHidden(true)
            Text("本组练习完成")
                .font(.title.weight(.semibold))
                .accessibilityAddTraits(.isHeader)
            Text("已复习 \(model.practiceEvents.count) 张。")
                .foregroundStyle(.secondary)
            if let next = model.practiceEvents.map(\.nextDueDay).min() {
                Label("这组卡片最早在 \(dateText(next)) 再复习", systemImage: "calendar")
                    .foregroundStyle(.secondary)
            }
            if let message = model.errorMessage {
                ReviewErrorNotice(model: model, message: message)
            }
            if model.dueCount > 0 {
                Text("今天还有 \(model.dueCount) 张待复习。")
            }
            HStack {
                Button("返回队列") { model.endPractice() }
                if model.dueCount > 0 {
                    startButton("再练一组")
                } else if let onReturnHome {
                    Button("回学习首页") {
                        model.endPractice()
                        onReturnHome()
                    }
                    .buttonStyle(.borderedProminent)
                    .accessibilityIdentifier("review.returnHome")
                }
            }
        }
        .reviewPanel()
        .accessibilityIdentifier("review.completed")
    }

    private func startButton(_ label: String) -> some View {
        Button(label) { model.startSession() }
            .buttonStyle(.borderedProminent)
            .controlSize(.large)
            .accessibilityIdentifier("review.start")
    }

    private func dateText(_ day: ReviewDay) -> String {
        "\(day.year)年\(day.month)月\(day.day)日"
    }
}

struct ReviewEnqueueButton: View {
    let model: ReviewModel
    let material: ReviewMaterial
    var identifier = "review.enqueue"
    var onEnqueue: (() -> Void)? = nil
    var onViewQueue: ((ReviewCard) -> Void)? = nil
    var compact = false
    @State private var failedSource: ReviewSourceKey?

    var body: some View {
        let card = model.snapshot.card(for: material)
        VStack(alignment: .leading, spacing: 6) {
            Button {
                if let card, let onViewQueue {
                    onViewQueue(card)
                } else if let onEnqueue {
                    onEnqueue()
                } else {
                    failedSource = model.enqueue(material) ? nil : material.source
                }
            } label: {
                if let card, onViewQueue != nil {
                    let label = card.isPaused ? "已暂停 · 管理" :
                        (model.isDue(card) ? "开始今日复习" : "查看复习计划")
                    Label(label, systemImage: card.isPaused ? "pause.circle" : "checkmark.circle")
                        .frame(maxWidth: compact ? nil : .infinity)
                        .help("已加入复习。不会重置这张卡片的进度。")
                } else if let card {
                    Label(card.isPaused ? "已暂停复习" : "已加入复习", systemImage: card.isPaused ? "pause.circle" : "checkmark")
                } else {
                    Label("加入复习", systemImage: "plus")
                        .frame(maxWidth: onViewQueue == nil || compact ? nil : .infinity)
                }
            }
            .disabled((onViewQueue == nil && onEnqueue == nil && card != nil) || material.expression.isEmpty)
            .accessibilityIdentifier(identifier)
            if failedSource == material.source && card == nil {
                Text("加入复习失败，请重试。")
                    .font(.caption)
                    .foregroundStyle(.secondary)
            }
        }
    }
}

private struct ReviewErrorNotice: View {
    let model: ReviewModel
    let message: String

    var body: some View {
        HStack(spacing: 12) {
            Label(message, systemImage: "exclamationmark.circle")
                .foregroundStyle(.secondary)
            Spacer()
            if model.canRetry {
                Button("重试") { model.retry() }
                    .accessibilityIdentifier("review.retry")
            }
        }
        .padding(11)
        .background(Color.orange.opacity(0.09), in: RoundedRectangle(cornerRadius: 8))
        .accessibilityIdentifier("review.error")
    }
}

private extension View {
    func reviewPanel() -> some View {
        padding(17)
            .frame(maxWidth: .infinity, alignment: .leading)
            .reviewPanelBackground()
    }

    func reviewPanelBackground() -> some View {
        background(HubColor.card, in: RoundedRectangle(cornerRadius: 12))
            .overlay {
                RoundedRectangle(cornerRadius: 12)
                    .strokeBorder(HubColor.hairline, lineWidth: 1)
                    .allowsHitTesting(false)
            }
    }
}
