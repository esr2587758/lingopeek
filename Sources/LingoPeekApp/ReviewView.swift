import Foundation
import LingobarCore
import SwiftUI

struct ReviewView: View {
    let model: ReviewModel
    @State private var cardToRemove: ReviewCard?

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
        .onReceive(NotificationCenter.default.publisher(for: .NSCalendarDayChanged)) { _ in
            if model.errorMessage == nil { model.reload() }
        }
        .onReceive(NotificationCenter.default.publisher(for: .NSSystemTimeZoneDidChange)) { _ in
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
                    .font(.largeTitle.weight(.semibold))
                    .accessibilityAddTraits(.isHeader)
                Text("按间隔回忆收藏和语料中的表达。")
                    .foregroundStyle(.secondary)
            }

            if let message = model.errorMessage {
                ReviewErrorNotice(model: model, message: message)
            }

            VStack(alignment: .leading, spacing: 12) {
                HStack(alignment: .center, spacing: 16) {
                    VStack(alignment: .leading, spacing: 5) {
                        Text("今日到期")
                            .font(.callout.weight(.medium))
                            .foregroundStyle(.secondary)
                        Text("\(model.dueCount) 张")
                            .font(.system(size: 32, weight: .semibold, design: .rounded))
                            .monospacedDigit()
                            .accessibilityIdentifier("review.due-count")
                    }
                    Spacer()
                    if model.dueCount > 0 {
                        startButton("开始短练习")
                    }
                }
                if model.dueCount > 0 {
                    Text("约 3 分钟 · 本组 \(min(ReviewSchedule.sessionLimit, model.dueCount)) 张")
                        .font(.callout)
                        .foregroundStyle(.secondary)
                }
            }
            .reviewPanel()

            if model.cards.isEmpty && model.errorMessage == nil {
                ContentUnavailableView(
                    "复习队列为空",
                    systemImage: "rectangle.stack",
                    description: Text("在收藏或语料详情中选择「加入复习」。")
                )
                .frame(maxWidth: .infinity)
            } else if !model.cards.isEmpty {
                if model.dueCount == 0 {
                    Label("今天没有待复习的卡片", systemImage: "checkmark.circle")
                        .foregroundStyle(.secondary)
                }
                queueList
            }
        }
    }

    private var queueList: some View {
        VStack(alignment: .leading, spacing: 8) {
            Text("队列")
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
        if model.isDue(card) { return "已到期" }
        return "下次复习 \(dateText(card.dueDay))"
    }

    @ViewBuilder
    private var practice: some View {
        if let card = model.currentCard {
            HStack {
                Text("短练习")
                    .font(.title.weight(.semibold))
                    .accessibilityAddTraits(.isHeader)
                Spacer()
                Button("结束练习") { model.endPractice() }
                    .keyboardShortcut(".", modifiers: .command)
                    .help("结束练习（⌘.）")
            }
            ProgressView(value: Double(model.practiceEvents.count), total: Double(model.totalInPractice)) {
                Text("第 \(model.sessionPosition) 张 · 共 \(model.totalInPractice) 张")
                    .monospacedDigit()
                    .foregroundStyle(.secondary)
            }
            if let message = model.errorMessage {
                ReviewErrorNotice(model: model, message: message)
            }
            if model.isRevealed {
                answerPanel(card.material)
                ratingPanel(card)
            } else {
                recallPanel(card.material)
            }
            if let event = model.practiceEvents.last {
                Label("上一张下次复习 \(dateText(event.nextDueDay))", systemImage: "calendar")
                    .font(.callout)
                    .foregroundStyle(.secondary)
            }
        }
    }

    private func recallPanel(_ material: ReviewMaterial) -> some View {
        VStack(alignment: .leading, spacing: 15) {
            Text("先回忆")
                .font(.headline)
                .accessibilityAddTraits(.isHeader)
            if !material.contexts.isEmpty {
                Picker("练习语境", selection: Binding(
                    get: { model.contextIndex },
                    set: { model.chooseContext($0) }
                )) {
                    Text("原始语境").tag(nil as Int?)
                    ForEach(material.contexts.indices, id: \.self) { index in
                        Text("已存语境 \(index + 1)").tag(Optional(index))
                    }
                }
                .fixedSize()
                .accessibilityIdentifier("review.context")
            }
            Text(recallCue(for: material))
                .font(.title2.weight(.medium))
                .fixedSize(horizontal: false, vertical: true)
                .accessibilityIdentifier("review.cue")
            Text(recallInstruction(for: material))
                .font(.callout)
                .foregroundStyle(.secondary)
            Button {
                model.reveal()
            } label: {
                HStack(spacing: 10) {
                    Text("揭晓答案")
                    Text("空格").font(.caption).opacity(0.8)
                }
            }
            .buttonStyle(.borderedProminent)
            .controlSize(.large)
            .keyboardShortcut(.space, modifiers: [])
            .accessibilityIdentifier("review.reveal")
        }
        .reviewPanel()
    }

    private func recallCue(for material: ReviewMaterial) -> String {
        let original = material.originalSentence.isEmpty ? material.expression : material.originalSentence
        let answer = model.selectedContext?.sentence ?? original
        let expression = material.expression
        let expressionKey = ReviewMaterial.normalizedExpressionKey(expression)
        let answerKey = ReviewMaterial.normalizedExpressionKey(answer)
        if model.selectedContext != nil {
            let cloze = answer.replacingOccurrences(of: expression, with: "____", options: .caseInsensitive)
            if cloze != answer { return cloze }
        }
        let meaning = model.selectedContext?.meaning ?? material.meaning
        if expressionKey != answerKey && expressionKey != ReviewMaterial.normalizedExpressionKey(meaning) {
            return expression
        }
        return expression.split(whereSeparator: \.isWhitespace).map { word in
            if word.count > 1, let initial = word.first, initial.isASCII, initial.isLetter {
                return "\(initial)____"
            }
            return "____"
        }.joined(separator: " ")
    }

    private func recallInstruction(for material: ReviewMaterial) -> String {
        if model.selectedContext != nil { return "试着回想这个表达在所选语境中的用法。" }
        if material.originalSentence.isEmpty { return "试着回想这个表达及其含义。" }
        return "试着回想原句和释义。"
    }

    private func answerPanel(_ material: ReviewMaterial) -> some View {
        VStack(alignment: .leading, spacing: 14) {
            if let context = model.selectedContext {
                answerField("已存语境", text: context.sentence)
                if !context.meaning.isEmpty { answerField("语境释义", text: context.meaning) }
                Divider()
            }
            if material.originalSentence.isEmpty {
                answerField("表达", text: material.expression)
                Text("这条资料暂无已存原句。")
                    .font(.callout)
                    .foregroundStyle(.secondary)
            } else {
                answerField("原句", text: material.originalSentence)
            }
            answerField("释义", text: material.meaning.isEmpty ? "这条资料暂无已存释义。" : material.meaning)
        }
        .reviewPanel()
        .accessibilityIdentifier("review.answer")
    }

    private func answerField(_ title: String, text: String) -> some View {
        VStack(alignment: .leading, spacing: 5) {
            Text(title)
                .font(.caption.weight(.semibold))
                .foregroundStyle(.secondary)
                .accessibilityAddTraits(.isHeader)
            Text(text)
                .font(.body)
                .fixedSize(horizontal: false, vertical: true)
                .textSelection(.enabled)
        }
    }

    private func ratingPanel(_ card: ReviewCard) -> some View {
        VStack(alignment: .leading, spacing: 9) {
            Text("回忆得怎么样？")
                .font(.headline)
                .accessibilityAddTraits(.isHeader)
            HStack(spacing: 8) {
                ratingButton("忘了", key: "1", rating: .forgot, attempt: card.attempt)
                ratingButton("模糊", key: "2", rating: .vague, attempt: card.attempt)
                ratingButton("记得", key: "3", rating: .remembered, attempt: card.attempt)
                ratingButton("熟练", key: "4", rating: .fluent, attempt: card.attempt)
            }
        }
    }

    private func ratingButton(_ title: String, key: KeyEquivalent, rating: ReviewRating, attempt: ReviewAttempt) -> some View {
        Button {
            model.score(rating, for: attempt)
        } label: {
            HStack(spacing: 7) {
                Text(title)
                Text(String(key.character))
                    .font(.caption.monospacedDigit())
                    .foregroundStyle(.secondary)
            }
            .fixedSize()
        }
        .controlSize(.large)
        .keyboardShortcut(key, modifiers: [])
        .accessibilityLabel(title)
        .accessibilityIdentifier("review.rate.\(rating.rawValue)")
    }

    private var completed: some View {
        VStack(alignment: .leading, spacing: 16) {
            Image(systemName: "checkmark.circle.fill")
                .font(.system(size: 26, weight: .medium))
                .foregroundStyle(Color.accentColor)
                .accessibilityHidden(true)
            Text("本组练习完成")
                .font(.title.weight(.semibold))
                .accessibilityAddTraits(.isHeader)
            Text("已复习 \(model.practiceEvents.count) 张。")
                .foregroundStyle(.secondary)
            if let next = model.practiceEvents.map(\.nextDueDay).min() {
                Label("本组最早下次复习 \(dateText(next))", systemImage: "calendar")
                    .foregroundStyle(.secondary)
            }
            if let message = model.errorMessage {
                ReviewErrorNotice(model: model, message: message)
            }
            HStack {
                Button("返回队列") { model.endPractice() }
                if model.dueCount > 0 { startButton("再练一组") }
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
    @State private var failed = false

    var body: some View {
        let card = model.snapshot.card(for: material)
        VStack(alignment: .leading, spacing: 6) {
            Button {
                failed = !model.enqueue(material)
            } label: {
                Label(card == nil ? "加入复习" : "已加入复习", systemImage: card == nil ? "plus" : "checkmark")
            }
            .disabled(card != nil || material.expression.isEmpty)
            .accessibilityIdentifier("review.enqueue")
            if failed && card == nil {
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
        background(.quaternary.opacity(0.34), in: RoundedRectangle(cornerRadius: 12))
            .overlay {
                RoundedRectangle(cornerRadius: 12)
                    .strokeBorder(.quaternary, lineWidth: 1)
                    .allowsHitTesting(false)
            }
    }
}
