import LingobarCore
import SwiftUI

struct GrowthHomeView: View {
    let dashboard: GrowthDashboard
    let onStartReview: () -> Void
    let onOpenSource: (GrowthSource) -> Void
    let onBrowseCollection: () -> Void
    let onBrowseCorpus: () -> Void

    var body: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: 16) {
                Text("学习")
                    .font(.system(size: 27, weight: .semibold))
                    .accessibilityAddTraits(.isHeader)
                reviewCard
                ViewThatFits(in: .horizontal) {
                    HStack(alignment: .top, spacing: 12) {
                        trendCard.frame(minWidth: 290)
                        resultsCard.frame(minWidth: 210)
                    }
                    VStack(spacing: 12) {
                        trendCard
                        resultsCard
                    }
                }
                forgottenCard
                sourcesCard
            }
            .frame(maxWidth: 800)
            .padding(.horizontal, 20)
            .padding(.vertical, 18)
            .frame(maxWidth: .infinity)
        }
        .foregroundStyle(GrowthColor.primary)
        .environment(\.colorScheme, .dark)
        .accessibilityIdentifier("growth.home")
    }

    private var reviewCard: some View {
        GrowthCard(highlighted: true) {
            ViewThatFits(in: .horizontal) {
                HStack(alignment: .center, spacing: 24) {
                    reviewStatus.fixedSize(horizontal: true, vertical: false)
                    Spacer(minLength: 0)
                    reviewAction.fixedSize()
                }

                VStack(alignment: .leading, spacing: 14) {
                    reviewStatus
                    reviewAction
                }
            }
        }
    }

    private var reviewStatus: some View {
        VStack(alignment: .leading, spacing: 8) {
            Label("今日到期", systemImage: "calendar")
                .font(.headline)
                .foregroundStyle(GrowthColor.review)
                .accessibilityAddTraits(.isHeader)

            HStack(alignment: .firstTextBaseline, spacing: 7) {
                Text(dashboard.dueCount, format: .number)
                    .font(.system(size: 44, weight: .semibold, design: .rounded))
                    .monospacedDigit()
                Text("张待复习")
                    .font(.subheadline)
                    .foregroundStyle(GrowthColor.secondary)
            }
            .accessibilityElement(children: .ignore)
            .accessibilityLabel("待复习 \(dashboard.dueCount) 张")

            if dashboard.dueCount == 0 {
                Text("到期卡片会出现在这里。也可以先从收藏加入复习。")
                    .font(.subheadline)
                    .foregroundStyle(GrowthColor.secondary)
            }
        }
    }

    @ViewBuilder
    private var reviewAction: some View {
        if dashboard.dueCount > 0 {
            Button(action: onStartReview) {
                Label("开始复习", systemImage: "play.fill")
            }
            .buttonStyle(.borderedProminent)
            .buttonBorderShape(.roundedRectangle(radius: 8))
            .controlSize(.large)
            .tint(GrowthColor.action)
            .keyboardShortcut("r", modifiers: [.command, .shift])
            .accessibilityIdentifier("growth.startReview")
            .accessibilityHint("开始一轮到期卡片复习")
        } else {
            Button(action: onBrowseCollection) {
                Label("查看收藏", systemImage: "star")
            }
            .buttonStyle(.bordered)
            .controlSize(.large)
            .accessibilityIdentifier("growth.browseCollection")
            .accessibilityHint("在收藏中把想记住的表达加入复习")
        }
    }

    private var trendCard: some View {
        GrowthCard {
            heading("近 7 天")
            if dashboard.encounterCount + dashboard.reviewCount == 0 {
                Text("完成一次划词查询或复习后，就能在这里看到记录。")
                    .font(.subheadline)
                    .foregroundStyle(GrowthColor.secondary)
            } else {
                GrowthTrendChart(days: dashboard.days, calendar: dashboard.calendar)
            }
            HStack(spacing: 14) {
                trendTotal("遇见", count: dashboard.encounterCount, symbol: "circle.fill", color: GrowthColor.encounter)
                trendTotal("复习", count: dashboard.reviewCount, symbol: "square.fill", color: GrowthColor.review)
            }
        }
    }

    private var resultsCard: some View {
        GrowthCard {
            heading("近 7 天复习结果")
            resultLine(
                "自评记得",
                tally: dashboard.selfRecall,
                empty: "暂无自评",
                unit: "次",
                hint: "选择记得或熟练的自评次数"
            )
            Divider()
            resultLine(
                "客观正确率",
                tally: dashboard.objectiveAccuracy,
                empty: "暂无判分记录",
                unit: "题",
                hint: "按有对错判定的作答计算"
            )
        }
    }

    private var forgottenCard: some View {
        GrowthCard {
            heading("重复遗忘")
            if dashboard.repeatedlyForgotten.isEmpty {
                Text("同一张卡片至少两次自评「忘了」后，可以在这里回看原文。")
                    .font(.subheadline)
                    .foregroundStyle(GrowthColor.secondary)
            } else {
                ForEach(dashboard.repeatedlyForgotten.prefix(3)) { item in
                    sourceButton(item.source, annotation: "忘了 \(item.count) 次")
                        .accessibilityIdentifier("growth.forgotten.\(item.id.uuidString)")
                }
            }
        }
    }

    private var sourcesCard: some View {
        GrowthCard {
            heading("回看语料")
            if dashboard.recentSources.isEmpty {
                Text("划词查询会留下可回看的语境，也可以在语料里查看收藏的表达。")
                    .font(.subheadline)
                    .foregroundStyle(GrowthColor.secondary)
            }
            ForEach(dashboard.recentSources.prefix(3)) { source in
                sourceButton(source)
                    .accessibilityIdentifier("growth.source.\(source.id.kind.rawValue).\(source.id.recordID.uuidString)")
            }
            Button(action: onBrowseCorpus) {
                Label("查看语料", systemImage: "books.vertical")
            }
            .buttonStyle(.bordered)
            .accessibilityIdentifier("growth.browseCorpus")
        }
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
            if let fraction = tally.fraction {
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
            onOpenSource(source)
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
            onOpenSource(source)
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
    static let highlight = Color(red: 0.12, green: 0.16, blue: 0.27)
    static let action = Color(red: 0.30, green: 0.39, blue: 0.75)
    static let encounter = Color(red: 0.43, green: 0.84, blue: 0.72)
    static let review = Color(red: 0.70, green: 0.76, blue: 1)
    static let warning = Color(red: 1, green: 0.78, blue: 0.51)
}
