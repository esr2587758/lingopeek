import LingobarCore
import SwiftUI

struct GrowthHomeView: View {
    @ObservedObject var state: LingobarHubState
    let dashboard: GrowthDashboard
    let isPreview: Bool
    private enum Step { case question, core, explanation, transfer, answer }
    @State private var step: Step = .question
    private var tryingTransfer: Bool { step == .transfer || step == .answer }
    @State private var showingExamples = false
    private var lessonIndex: Int { state.starterIndex }
    private var lesson: StarterLesson { state.currentLesson }
    private var readingText: String {
        if step == .core, let core = lesson.practice?.core { return core }
        return tryingTransfer ? lesson.practice?.example ?? lesson.sentence : lesson.sentence
    }

    private func resetExample() {
        step = .question
    }

    private var hasMaterials: Bool { state.materialsSection != .home }
    private var hasActivity: Bool { dashboard.encounterCount + dashboard.reviewCount > 0 }
    private var review: ReviewModel { state.learning.review }

    var body: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: 16) {
                HStack {
                    Text("学习首页")
                        .font(.system(size: 25, weight: .bold))
                        .accessibilityAddTraits(.isHeader)
                    Spacer()
                    if hasMaterials {
                        Button(showingExamples ? "返回进度" : "练习精读") {
                            if !showingExamples, state.collectionItems.contains(where: {
                                $0.source == lesson.source && $0.sourceText == lesson.sentence
                            }) {
                                state.nextLesson(preferUnsaved: true)
                            }
                            showingExamples.toggle()
                            resetExample()
                        }
                        .accessibilityIdentifier("growth.showExamples")
                    }
                    Button { state.beginEntry() } label: {
                        Label(state.retainedDraft == nil ? "添加表达" : "继续编辑",
                              systemImage: state.retainedDraft == nil ? "plus" : "pencil")
                    }
                    .buttonStyle(.bordered)
                    .accessibilityIdentifier("growth.add")
                }

                if let message = review.errorMessage {
                    GrowthCard {
                        Label(message, systemImage: "exclamationmark.triangle")
                            .foregroundStyle(GrowthColor.warning)
                        Button("打开复习") { state.selectedSection = .review }
                    }
                } else if showingExamples || (review.cards.isEmpty && !hasMaterials) {
                    exampleCard
                } else {
                    reviewCard
                }

                if !isPreview && (!hasMaterials || (!AppDistribution.isStore && !state.settings.settingsSetupGate.isReady)) {
                    gettingStarted
                }
                if hasActivity {
                    ViewThatFits(in: .horizontal) {
                        HStack(alignment: .top, spacing: 12) {
                            trendCard.frame(minWidth: 286)
                            resultsCard.frame(minWidth: 198)
                        }
                        VStack(spacing: 12) {
                            trendCard
                            resultsCard
                        }
                    }
                }
                if !dashboard.repeatedlyForgotten.isEmpty { forgottenCard }
                if !dashboard.recentSources.isEmpty { sourcesCard }
            }
            .frame(maxWidth: 800)
            .padding(.horizontal, 20)
            .padding(.vertical, 18)
            .frame(maxWidth: .infinity)
        }
        .foregroundStyle(GrowthColor.primary)
        .accessibilityIdentifier("growth.home")
    }

    private var exampleCard: some View {
        GrowthCard(highlighted: true) {
            HStack(spacing: 12) {
                Picker("精读内容", selection: Binding(
                    get: { state.lessonTrack },
                    set: { track in
                        // AppKit delivers the segmented control action during the
                        // current view update. Publish the new lesson afterwards.
                        Task { @MainActor in
                            resetExample()
                            state.chooseLessons(track)
                        }
                    }
                )) {
                    ForEach(StarterLesson.Track.allCases) { track in
                        Text(track.rawValue).tag(track)
                    }
                }
                .labelsHidden()
                .pickerStyle(.segmented)
                .frame(width: 216)
                .accessibilityIdentifier("growth.track")
                Text("\(lessonIndex + 1) / \(state.lessonTrack.lessons.count)")
                    .monospacedDigit()
                    .font(.callout.weight(.semibold))
                    .foregroundStyle(GrowthColor.review)
                Spacer()
                SentenceAudioButton(text: readingText)
            }
            Text(step == .transfer
                 ? AttributedString(readingText)
                 : HighlightedExpression(readingText, expression: lesson.expression).attributed)
                .font(.system(size: 23, weight: .medium, design: .serif))
                .lineSpacing(4)
                .fixedSize(horizontal: false, vertical: true)
                .padding(.vertical, 4)
            if tryingTransfer, let practice = lesson.practice {
                Text(step == .answer ? practice.answer : "换个场景，还能读懂吗？试着用自己的话说一遍。")
                    .foregroundStyle(step == .answer ? GrowthColor.primary : GrowthColor.secondary)
                    .fixedSize(horizontal: false, vertical: true)
            } else if step == .core {
                Text("先读这个简化版。想一想，原句还补充了什么？")
                    .foregroundStyle(GrowthColor.secondary)
            } else if step == .explanation {
                Text(lesson.translation)
                    .font(.body)
                Text(lesson.tip)
                    .font(.callout)
                    .foregroundStyle(GrowthColor.secondary)
                    .fixedSize(horizontal: false, vertical: true)
            } else {
                Text(lesson.practice?.question ?? "猜一猜，\(lesson.expression) 在这句话里是什么意思？")
                    .foregroundStyle(GrowthColor.secondary)
                    .fixedSize(horizontal: false, vertical: true)
            }
            HStack(spacing: 12) {
                if tryingTransfer {
                    Button(step == .answer ? "再试一次" : "对照答案") { step = step == .answer ? .transfer : .answer }
                        .buttonStyle(GrowthPrimaryAction())
                        .accessibilityIdentifier("growth.compare")
                    Button("回到原句") { step = .explanation }
                        .buttonStyle(.borderless)
                        .foregroundStyle(GrowthColor.review)
                } else if step == .explanation {
                    let saved = state.collectionItems.first {
                        $0.sourceText == lesson.sentence && $0.title == lesson.expression && $0.source == lesson.source
                    }
                    Button {
                        state.collectStarterPhrase(lesson)
                    } label: {
                        Label(saved == nil ? (lesson.expression.count > 17 ? "收藏表达" : "收藏 " + lesson.expression) : "查看收藏",
                              systemImage: saved == nil ? "star" : "star.fill")
                    }
                    .buttonStyle(GrowthPrimaryAction())
                    .accessibilityIdentifier("growth.collectExample")
                    if lesson.practice != nil {
                        Button("换个场景") { step = .transfer }
                            .buttonStyle(.borderless)
                            .foregroundStyle(GrowthColor.review)
                            .accessibilityIdentifier("growth.transfer")
                    }
                    Button("再想一次") { resetExample() }
                        .buttonStyle(.borderless)
                        .foregroundStyle(GrowthColor.review)
                } else if step == .question, lesson.practice?.core != nil {
                    Button("先看主干") { step = .core }
                        .buttonStyle(GrowthPrimaryAction())
                        .accessibilityIdentifier("growth.core")
                    Button("直接看解析") { step = .explanation }
                        .buttonStyle(.borderless)
                        .foregroundStyle(GrowthColor.review)
                } else {
                    Button(step == .core ? "还原整句" : (lesson.practice == nil ? "查看释义" : "看解析")) {
                        step = .explanation
                    }
                        .buttonStyle(GrowthPrimaryAction())
                        .accessibilityIdentifier("growth.revealExample")
                }
                Spacer()
                Button {
                    resetExample()
                    state.nextLesson()
                } label: {
                    Label("换一句", systemImage: "arrow.right")
                }
                .buttonStyle(.borderless)
                .foregroundStyle(GrowthColor.review)
                .accessibilityIdentifier("growth.nextExample")
            }
            .padding(.top, 5)
        }
    }

    private var gettingStarted: some View {
        GrowthCard {
            if AppDistribution.isStore {
                heading("读自己的句子")
                Text("用「添加表达」记下搭配和原句。复习时可以看原句、补短语，也可以看中文回想英文。")
                Text("也可在支持的应用中选中英文，从「服务」选择「在 LingoPeek 中学习」。加入前可以编辑，不会自动发送。")
                    .foregroundStyle(GrowthColor.secondary)
                    .font(.callout)
                    .fixedSize(horizontal: false, vertical: true)
                if !state.settings.setupGateStatus.aiAccessConfigured {
                    Divider()
                    setupStep("为自己的句子开启语感和长句解析", detail: "需连接 AI 服务。内置精读、收藏与复习可离线使用。", section: .ai)
                }
            } else if state.settings.settingsSetupGate.isReady {
                heading("在其他应用里试试")
                shortcutRow("划词", keys: state.settings.selectionHotKeyDisplay, detail: "先选中一句英文，再按快捷键查看结果。")
                Divider()
                shortcutRow("输入", keys: state.settings.inputHotKeyDisplay, detail: "输入中文或英文，试着换一种自然的英文表达。")
                Button("修改快捷键") { state.showSettings(.trigger) }
                    .buttonStyle(.borderless)
                    .foregroundStyle(GrowthColor.review)
            } else {
                heading("在其他应用里划词")
                Text("完成下面两项设置，就能查询网页和文档里选中的英文。")
                    .font(.callout)
                    .foregroundStyle(GrowthColor.secondary)
                    .fixedSize(horizontal: false, vertical: true)
                setupStep("连接 AI 服务", detail: "翻译和改写会把原文发给你选择的服务商。", section: .ai)
                Divider()
                setupStep("允许读取选区", detail: "通过 macOS 辅助功能获取选中的文字。", section: .permissions)
            }
        }
    }

    private func setupStep(_ title: String, detail: String, section: LingobarSettingsSectionID) -> some View {
        let complete = !state.settings.settingsSetupGate.sectionIDsNeedingAttention.contains(section)
        return Button {
            state.showSettings(section)
        } label: {
            HStack(spacing: 12) {
                Image(systemName: complete ? "checkmark.circle.fill" : "circle")
                    .foregroundStyle(complete ? GrowthColor.encounter : GrowthColor.secondary)
                    .accessibilityHidden(true)
                VStack(alignment: .leading, spacing: 3) {
                    Text(title).font(.body.weight(.semibold))
                    Text(detail).font(.callout).foregroundStyle(GrowthColor.secondary)
                        .fixedSize(horizontal: false, vertical: true)
                }
                Spacer(minLength: 4)
                Text(complete ? "已设置" : "去设置")
                    .foregroundStyle(complete ? GrowthColor.secondary : GrowthColor.review)
                    .fixedSize()
                Image(systemName: "chevron.right").font(.caption).foregroundStyle(GrowthColor.secondary)
            }
            .multilineTextAlignment(.leading)
            .padding(.vertical, 3)
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .accessibilityIdentifier("growth.setup.\(section.rawValue)")
    }

    private func shortcutRow(_ title: String, keys: [String], detail: String) -> some View {
        HStack(spacing: 12) {
            VStack(alignment: .leading, spacing: 3) {
                Text(title).font(.headline)
                Text(detail).font(.callout).foregroundStyle(GrowthColor.secondary)
            }
            Spacer()
            Text(keys.joined())
                .font(.system(.title3, design: .rounded, weight: .semibold))
                .foregroundStyle(GrowthColor.review)
                .padding(.horizontal, 9).padding(.vertical, 6)
                .background(HubColor.chip, in: .rect(cornerRadius: 6))
        }
    }

    private var reviewCard: some View {
        GrowthCard(highlighted: true) {
            HStack(spacing: 18) {
                VStack(alignment: .leading, spacing: 8) {
                    if dashboard.dueCount > 0 {
                        Label("今日复习", systemImage: "calendar")
                            .font(.headline)
                            .foregroundStyle(GrowthColor.review)
                        HStack(alignment: .firstTextBaseline, spacing: 7) {
                            Text(dashboard.dueCount, format: .number)
                                .font(.system(size: 40, weight: .semibold, design: .rounded))
                                .monospacedDigit()
                            Text("张待复习").foregroundStyle(GrowthColor.secondary)
                        }
                        .accessibilityElement(children: .ignore)
                        .accessibilityLabel("待复习 \(dashboard.dueCount) 张")
                    } else if let due = review.nextDueDay {
                        Label("今天没有待复习的卡片", systemImage: "checkmark.circle.fill")
                            .font(.headline)
                            .foregroundStyle(GrowthColor.encounter)
                        Text("下次复习 · \(due.year.formatted(.number.grouping(.never))) 年 \(due.month) 月 \(due.day) 日")
                            .font(.title2.weight(.semibold))
                    } else if !review.cards.isEmpty {
                        heading("复习已暂停")
                        Text("在复习列表恢复卡片后，就可以继续练习。")
                            .foregroundStyle(GrowthColor.secondary)
                    } else {
                        heading("选一个想记住的表达")
                        Text("在「\(state.materialsSection.title)」里点「加入复习」，就能开始第一次练习。")
                            .foregroundStyle(GrowthColor.secondary)
                    }
                }
                .fixedSize(horizontal: false, vertical: true)
                Spacer(minLength: 0)
                reviewAction.fixedSize()
            }
        }
    }

    @ViewBuilder
    private var reviewAction: some View {
        if dashboard.dueCount > 0 {
            Button(action: state.startReview) {
                Label(review.phase == .practice ? "继续复习" : "开始复习", systemImage: "play.fill")
            }
            .buttonStyle(GrowthPrimaryAction())
            .keyboardShortcut("r", modifiers: [.command, .shift])
            .accessibilityIdentifier("growth.startReview")
            .accessibilityHint("开始一轮到期卡片复习")
        } else if !review.cards.isEmpty {
            Button("查看复习列表") {
                if review.phase == .completed { review.endPractice() }
                state.selectedSection = .review
            }
            .buttonStyle(.bordered)
            .controlSize(.large)
            .accessibilityIdentifier("growth.reviewQueue")
        } else {
            Button("查看\(state.materialsSection.title)", action: state.browseMaterials)
                .buttonStyle(GrowthPrimaryAction())
                .accessibilityIdentifier("growth.browseMaterials")
        }
    }

    private var trendCard: some View {
        GrowthCard {
            heading("近 7 天")
            GrowthTrendChart(days: dashboard.days, calendar: dashboard.calendar)
            HStack(spacing: 14) {
                trendTotal("遇见", count: dashboard.encounterCount, symbol: "circle.fill", color: GrowthColor.encounter)
                trendTotal("复习", count: dashboard.reviewCount, symbol: "square.fill", color: GrowthColor.review)
            }
        }
    }

    private var resultsCard: some View {
        GrowthCard {
            heading("近 7 天复习")
            resultLine(
                "自评记得",
                tally: dashboard.selfRecall,
                empty: "还没有复习记录",
                unit: "次",
                hint: "选择记得或熟练的自评次数"
            )
            if dashboard.objectiveAccuracy.total > 0 {
                Divider()
                resultLine(
                    "答题正确率", tally: dashboard.objectiveAccuracy, empty: "",
                    unit: "题", hint: "按有对错判定的作答计算"
                )
            } else if dashboard.distinctRecall.total > 0 {
                Text("练过 \(dashboard.distinctRecall.total) 个不同表达，最近一次自评记得 \(dashboard.distinctRecall.successes) 个。")
                    .font(.callout)
                    .foregroundStyle(GrowthColor.secondary)
                    .fixedSize(horizontal: false, vertical: true)
            } else {
                Text("选择「记得」或「熟练」时计入自评记得次数。")
                    .font(.caption)
                    .foregroundStyle(GrowthColor.secondary)
                    .fixedSize(horizontal: false, vertical: true)
            }
        }
    }

    private var forgottenCard: some View {
        GrowthCard {
            heading("再看一遍")
            ForEach(dashboard.repeatedlyForgotten.prefix(3)) { item in
                sourceButton(item.source, annotation: "忘了 \(item.count) 次")
                    .accessibilityIdentifier("growth.forgotten.\(item.id.uuidString)")
            }
        }
    }

    private var sourcesCard: some View {
        GrowthCard {
            HStack {
                heading("最近的学习资料")
                Spacer()
                if !state.corpus.entries.isEmpty {
                    Button("查看语料") { state.showCorpus(nil) }
                        .buttonStyle(.borderless)
                        .foregroundStyle(GrowthColor.review)
                        .accessibilityIdentifier("growth.browseCorpus")
                }
            }
            ForEach(distinctSources) { source in
                sourceButton(source)
                    .accessibilityIdentifier("growth.source.\(source.id.kind.rawValue).\(source.id.recordID.uuidString)")
            }
        }
    }

    private var distinctSources: [GrowthSource] {
        var seen = Set<String>()
        var results: [GrowthSource] = []
        for source in dashboard.recentSources {
            if seen.insert(ReviewMaterial.normalizedExpressionKey(source.text)).inserted { results.append(source) }
            if results.count == 3 { break }
        }
        return results
    }

    private func heading(_ title: String) -> some View {
        Text(title)
            .font(.headline)
            .accessibilityAddTraits(.isHeader)
    }

    private func trendTotal(_ label: String, count: Int, symbol: String, color: Color) -> some View {
        HStack(spacing: 5) {
            Image(systemName: symbol)
                .font(.system(size: 7))
                .foregroundStyle(color)
                .accessibilityHidden(true)
            Text(label)
                .foregroundStyle(GrowthColor.secondary)
            Text(count, format: .number)
                .fontWeight(.semibold)
                .monospacedDigit()
        }
        .font(.caption)
        .accessibilityElement(children: .combine)
    }

    private func resultLine(
        _ label: String,
        tally: GrowthDashboard.Tally,
        empty: String,
        unit: String,
        hint: String
    ) -> some View {
        VStack(alignment: .leading, spacing: 4) {
            Text(label)
                .font(.subheadline)
                .foregroundStyle(GrowthColor.secondary)
            if tally.total > 0 && tally.total < 5 {
                Text("\(tally.successes) / \(tally.total) \(unit)")
                    .font(.title2.weight(.semibold))
                    .monospacedDigit()
            } else if let fraction = tally.fraction {
                HStack(alignment: .firstTextBaseline, spacing: 7) {
                    Text(fraction, format: .percent.precision(.fractionLength(0)))
                        .font(.title2.weight(.semibold))
                    Text("\(tally.successes) / \(tally.total) \(unit)")
                        .font(.caption)
                        .foregroundStyle(GrowthColor.secondary)
                }
                .monospacedDigit()
            } else {
                Text(empty)
                    .font(.subheadline.weight(.medium))
            }
        }
        .accessibilityElement(children: .combine)
        .accessibilityHint(hint)
    }

    private func sourceButton(_ source: GrowthSource, annotation: String? = nil) -> some View {
        let destination: LingobarHubSection = switch source.id.kind {
        case .collection: .collection
        case .history: .history
        case .corpus: .corpus
        }
        let hint = "在「\(destination.title)」中查看这条记录"
        let spokenLabel = [destination.title, source.text, source.detail, annotation ?? ""]
            .filter { !$0.isEmpty }
            .joined(separator: "，")

        return Button {
            state.openGrowthSource(source)
        } label: {
            HStack(spacing: 10) {
                VStack(alignment: .leading, spacing: 3) {
                    Text(source.text)
                        .font(.subheadline.weight(.medium))
                        .lineLimit(2)
                    if !source.detail.isEmpty {
                        Text(source.detail)
                            .foregroundStyle(GrowthColor.secondary)
                            .font(.caption)
                            .lineLimit(1)
                    }
                }
                Spacer(minLength: 0)
                VStack(alignment: .trailing, spacing: 3) {
                    Label(destination.title, systemImage: destination.symbolName)
                        .font(.caption.weight(.semibold))
                        .padding(.horizontal, 8)
                        .padding(.vertical, 4)
                        .background(.black.opacity(0.28), in: .rect(cornerRadius: 6))
                    if let annotation {
                        Text(annotation)
                            .font(.caption)
                            .foregroundStyle(GrowthColor.warning)
                            .monospacedDigit()
                    }
                }
                .fixedSize()
                Image(systemName: "chevron.right")
                    .font(.caption2)
                    .foregroundStyle(GrowthColor.secondary)
                    .accessibilityHidden(true)
            }
            .padding(.vertical, 3)
            .multilineTextAlignment(.leading)
        }
        .buttonStyle(.bordered)
        .buttonBorderShape(.roundedRectangle(radius: 7))
        .controlSize(.large)
        .focusable()
        .onKeyPress(keys: [.space, .return], phases: .down) { _ in
            state.openGrowthSource(source)
            return .handled
        }
        .help(hint)
        .accessibilityLabel(Text(spokenLabel))
        .accessibilityHint(Text(hint))
    }
}

private struct GrowthTrendChart: View {
    let days: [GrowthDashboard.Day]
    let calendar: Calendar

    private var peak: Int {
        max(1, days.map { max($0.encounters, $0.reviews) }.max() ?? 1)
    }

    var body: some View {
        let peak = peak
        HStack(alignment: .bottom, spacing: 4) {
            ForEach(days) { day in
                let month = calendar.component(.month, from: day.id)
                let date = calendar.component(.day, from: day.id)
                let isToday = day.id == days.last?.id
                VStack(spacing: 6) {
                    HStack(alignment: .bottom, spacing: 3) {
                        bar(day.encounters, peak: peak, color: GrowthColor.encounter, cornerRadius: 4)
                        bar(day.reviews, peak: peak, color: GrowthColor.review, cornerRadius: 1)
                    }
                    .frame(height: 48, alignment: .bottom)

                    Text(isToday ? "今天" : "\(month)/\(date)")
                        .font(.caption2)
                        .foregroundStyle(isToday ? GrowthColor.primary : GrowthColor.secondary)
                        .monospacedDigit()
                }
                .frame(maxWidth: .infinity)
                .accessibilityElement(children: .ignore)
                .accessibilityLabel("\(month) 月 \(date) 日，遇见 \(day.encounters) 次，复习 \(day.reviews) 次")
            }
        }
        .accessibilityElement(children: .contain)
        .accessibilityLabel("每日遇见和复习次数")
    }

    private func bar(_ count: Int, peak: Int, color: Color, cornerRadius: CGFloat) -> some View {
        let height = count == 0 ? 2 : max(4, 44 * CGFloat(count) / CGFloat(peak))
        return RoundedRectangle(cornerRadius: cornerRadius)
            .fill(count == 0 ? GrowthColor.track : color)
            .frame(width: 8, height: height)
    }
}

private struct GrowthPrimaryAction: ButtonStyle {
    func makeBody(configuration: Configuration) -> some View {
        configuration.label
            .font(.system(size: 13, weight: .semibold))
            .foregroundStyle(.white)
            .padding(.horizontal, 15)
            .padding(.vertical, 9)
            .background(GrowthColor.action.opacity(configuration.isPressed ? 0.75 : 1), in: .rect(cornerRadius: 8))
    }
}

private struct GrowthCard<Content: View>: View {
    var highlighted = false
    @ViewBuilder var content: Content

    var body: some View {
        VStack(alignment: .leading, spacing: 10) {
            content
        }
        .padding(14)
        .frame(maxWidth: .infinity, alignment: .leading)
        .background(highlighted ? GrowthColor.highlight : GrowthColor.surface, in: .rect(cornerRadius: 12))
        .overlay {
            RoundedRectangle(cornerRadius: 12)
                .strokeBorder(highlighted ? GrowthColor.action.opacity(0.35) : GrowthColor.border)
                .allowsHitTesting(false)
                .accessibilityHidden(true)
        }
    }
}

private enum GrowthColor {
    static let primary = Color.white.opacity(0.94)
    static let secondary = Color.white.opacity(0.72)
    static let surface = Color.white.opacity(0.055)
    static let border = Color.white.opacity(0.11)
    static let track = Color.white.opacity(0.16)
    static var highlight: Color { AppSettings.appearanceScheme.lessonBackground }
    static var action: Color { AppSettings.appearanceScheme.actionFill }
    static let encounter = Color(red: 0.43, green: 0.84, blue: 0.72)
    static var review: Color { HubColor.accentText }
    static let warning = Color(red: 1, green: 0.78, blue: 0.51)
}
