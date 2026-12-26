import LingobarCore
import SwiftUI

struct HubReadingPalette {
    let scheme: ColorScheme

    var sidebar: Color { surface(light: 0xEEF0F5, dark: 0x232730) }
    var canvas: Color { surface(light: 0xF7F8FB, dark: 0x1A1D25) }
    var paper: Color { surface(light: 0xFFFFFF, dark: 0x1F232D) }
    var well: Color { surface(light: 0xF3F5F9, dark: 0x242933) }
    var accent: Color { surface(light: 0x3D4F9E, dark: 0xB1C0FF) }
    var emphasis: Color { surface(light: 0x4356A5, dark: 0x4E61AF) }
    var selection: Color { surface(light: 0xE1E7FC, dark: 0x303C5B) }
    var line: Color { .primary.opacity(scheme == .dark ? 0.12 : 0.10) }

    private func surface(light: UInt32, dark: UInt32) -> Color {
        let rgb = scheme == .dark ? dark : light
        return Color(
            red: Double((rgb >> 16) & 0xFF) / 255,
            green: Double((rgb >> 8) & 0xFF) / 255,
            blue: Double(rgb & 0xFF) / 255
        )
    }
}

struct CorpusView: View {
    let index: CorpusIndex
    var selectedEntryID: UUID? = nil
    let onRevisit: (CorpusReference) -> Void
    let onAddToReview: (CorpusEntry, CorpusContext?) -> Void

    @Environment(\.colorScheme) private var scheme
    @State private var query = ""
    @State private var filter = CorpusFilter.all
    @State private var entryID: UUID?
    @State private var contextID: UUID?
    @FocusState private var searchFocused: Bool
    @FocusState private var listFocused: Bool

    private var palette: HubReadingPalette { HubReadingPalette(scheme: scheme) }

    var body: some View {
        let entries = index.filtered(query: query, filter: filter)
        let entry = entries.first { $0.id == entryID } ?? entries.first

        VStack(alignment: .leading, spacing: 16) {
            VStack(alignment: .leading, spacing: 7) {
                Text("语料")
                    .font(.system(size: 28, weight: .semibold))
                    .accessibilityAddTraits(.isHeader)
                Text("遇见按成功的选区查询计数，旧历史每条最多计一次，重访和收藏不计。")
                    .font(.callout)
                    .foregroundStyle(.secondary)
                    .fixedSize(horizontal: false, vertical: true)
            }

            HStack(spacing: 10) {
                searchField
                Menu {
                    Picker("语料筛选", selection: $filter) {
                        ForEach(CorpusFilter.allCases) { option in
                            Text(option.title).tag(option)
                        }
                    }
                } label: {
                    Label(filter.title, systemImage: "line.3.horizontal.decrease")
                        .font(.callout.weight(.medium))
                }
                .menuStyle(.borderlessButton)
                .fixedSize()
                .padding(.horizontal, 9)
                .frame(height: 32)
                .background(palette.paper, in: RoundedRectangle(cornerRadius: 7))
                .overlay { controlOutline() }
                .accessibilityLabel("语料筛选")
                .accessibilityValue(filter.title)
                .accessibilityIdentifier("corpus.filter")
            }

            if let entry {
                GeometryReader { available in
                    HStack(spacing: 0) {
                        entryList(entries, selectedID: entry.id)
                            .frame(width: min(206, max(146, available.size.width * 0.29)))
                            .background(palette.well)
                        Rectangle()
                            .fill(palette.line)
                            .frame(width: 1)
                            .accessibilityHidden(true)
                        detail(entry)
                            .id(entry.id)
                    }
                    .background(palette.paper)
                    .clipShape(RoundedRectangle(cornerRadius: 12))
                    .overlay {
                        RoundedRectangle(cornerRadius: 12)
                            .strokeBorder(palette.line)
                            .allowsHitTesting(false)
                    }
                }
            } else {
                ContentUnavailableView(
                    index.entries.isEmpty ? "还没有语料" : "找不到匹配的语料",
                    systemImage: index.entries.isEmpty ? "text.book.closed" : "magnifyingglass",
                    description: Text(index.entries.isEmpty ? "查询或收藏的词和短语会出现在这里。" : "试试其他关键词或筛选条件。")
                )
                .frame(maxWidth: .infinity, maxHeight: .infinity)
                .background(palette.paper, in: RoundedRectangle(cornerRadius: 12))
            }
        }
        .padding(.horizontal, 23)
        .padding(.vertical, 20)
        .frame(maxWidth: .infinity, maxHeight: .infinity)
        .foregroundStyle(.primary)
        .background(palette.canvas)
        .onChange(of: selectedEntryID, initial: true) { _, id in
            guard let id else { return }
            query = ""
            filter = .all
            selectEntry(id)
        }
    }

    private var searchField: some View {
        HStack(spacing: 8) {
            Image(systemName: "magnifyingglass")
                .foregroundStyle(.secondary)
                .accessibilityHidden(true)
            TextField("搜索表达、释义或来源", text: $query)
                .textFieldStyle(.plain)
                .focused($searchFocused)
                .accessibilityIdentifier("corpus.search")
            if !query.isEmpty {
                Button {
                    query = ""
                    searchFocused = true
                } label: {
                    Image(systemName: "xmark.circle.fill")
                        .foregroundStyle(.secondary)
                }
                .buttonStyle(.plain)
                .accessibilityLabel("清空搜索")
                .accessibilityIdentifier("corpus.clearSearch")
            }
        }
        .font(.callout)
        .padding(.horizontal, 11)
        .frame(height: 32)
        .background(palette.paper, in: RoundedRectangle(cornerRadius: 7))
        .overlay { controlOutline(focused: searchFocused) }
    }

    private func controlOutline(focused: Bool = false) -> some View {
        RoundedRectangle(cornerRadius: 7)
            .strokeBorder(focused ? palette.accent : palette.line)
            .allowsHitTesting(false)
    }

    private func entryList(_ entries: [CorpusEntry], selectedID: UUID) -> some View {
        VStack(alignment: .leading, spacing: 0) {
            Text("\(entries.count) 个表达")
                .font(.caption.weight(.medium).monospacedDigit())
                .foregroundStyle(.secondary)
                .padding(.leading, 14)
                .frame(height: 36)
                .accessibilityAddTraits(.isHeader)

            ScrollViewReader { proxy in
                ScrollView {
                    LazyVStack(alignment: .leading, spacing: 3) {
                        ForEach(entries) { entry in
                            entryRow(entry, selected: entry.id == selectedID)
                                .id(entry.id)
                        }
                    }
                    .padding(.horizontal, 8)
                    .padding(.bottom, 8)
                }
                .focusable()
                .focused($listFocused)
                .onMoveCommand { direction in
                    guard direction == .up || direction == .down,
                          let position = entries.firstIndex(where: { $0.id == selectedID }) else { return }
                    let next = position + (direction == .up ? -1 : 1)
                    if entries.indices.contains(next) {
                        selectEntry(entries[next].id)
                    }
                }
                .onChange(of: selectedID, initial: true) { _, id in
                    proxy.scrollTo(id)
                }
                .accessibilityLabel("语料表达")
                .accessibilityIdentifier("corpus.entries")
            }
        }
    }

    private func entryRow(_ entry: CorpusEntry, selected: Bool) -> some View {
        Button {
            selectEntry(entry.id)
            listFocused = true
        } label: {
            VStack(alignment: .leading, spacing: 4) {
                Text(entry.expression)
                    .font(.system(size: 14, weight: selected ? .semibold : .medium))
                    .foregroundStyle(selected ? palette.accent : .primary)
                    .lineLimit(2)
                Text(encounterLabel(for: entry))
                    .font(.caption)
                    .foregroundStyle(.secondary)
            }
            .padding(.horizontal, 11)
            .padding(.vertical, 8)
            .frame(maxWidth: .infinity, alignment: .leading)
            .background(selected ? palette.selection : .clear, in: RoundedRectangle(cornerRadius: 7))
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .focusable(false)
        .accessibilityAddTraits(selected ? .isSelected : [])
    }

    private func selectEntry(_ id: UUID) {
        entryID = id
        contextID = nil
    }

    private func encounterLabel(for entry: CorpusEntry) -> String {
        if entry.encounterCount > 0 { return "遇见 \(entry.encounterCount) 次" }
        return entry.isCollected ? "来自收藏" : "来自历史"
    }

    private func detail(_ entry: CorpusEntry) -> some View {
        let context = entry.contexts.first { $0.id == contextID } ?? entry.contexts.first
        return VStack(alignment: .leading, spacing: 0) {
            ViewThatFits(in: .horizontal) {
                HStack(alignment: .top, spacing: 16) {
                    detailHeading(entry, singleLine: true)
                    Spacer(minLength: 0)
                    addToReview(entry, context: context)
                }
                VStack(alignment: .leading, spacing: 12) {
                    detailHeading(entry)
                    addToReview(entry, context: context)
                }
            }
            .padding(.horizontal, 23)
            .padding(.vertical, 17)

            Divider()
                .padding(.horizontal, 23)

            ScrollView {
                VStack(alignment: .leading, spacing: 14) {
                    HStack {
                        Text("原句")
                            .font(.subheadline.weight(.semibold))
                            .foregroundStyle(.secondary)
                            .accessibilityAddTraits(.isHeader)
                        Spacer()
                        if entry.contexts.count > 1, let context {
                            contextMenu(entry, context: context)
                        }
                    }
                    if let context {
                        contextDetail(context, expression: entry.expression)
                    }
                }
                .frame(maxWidth: .infinity, alignment: .leading)
                .padding(.horizontal, 23)
                .padding(.vertical, 17)
            }
            .accessibilityIdentifier("corpus.detail")
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .topLeading)
    }

    private func detailHeading(_ entry: CorpusEntry, singleLine: Bool = false) -> some View {
        VStack(alignment: .leading, spacing: 5) {
            Text(entry.expression)
                .font(.system(size: 26, weight: .semibold))
                .fixedSize(horizontal: singleLine, vertical: true)
                .textSelection(.enabled)
                .accessibilityAddTraits(.isHeader)
            Text([encounterLabel(for: entry), entry.lastEncounteredAt.map {
                "上次 \($0.formatted(corpusDateFormat))"
            }].compactMap { $0 }.joined(separator: "  ·  "))
                .font(.caption)
                .foregroundStyle(.secondary)
                .fixedSize(horizontal: singleLine, vertical: true)
        }
    }

    private func addToReview(_ entry: CorpusEntry, context: CorpusContext?) -> some View {
        Button {
            onAddToReview(entry, context)
        } label: {
            Label("加入复习", systemImage: "plus")
        }
        .buttonStyle(CorpusPrimaryActionStyle(fill: palette.emphasis))
        .fixedSize()
        .accessibilityIdentifier("corpus.addToReview")
    }

    private func contextMenu(_ entry: CorpusEntry, context: CorpusContext) -> some View {
        let position = (entry.contexts.firstIndex { $0.id == context.id } ?? 0) + 1
        return Menu {
            Picker("选择语境", selection: Binding(get: { context.id }, set: { contextID = $0 })) {
                ForEach(entry.contexts) { item in
                    Text(contextTitle(item)).tag(item.id)
                }
            }
        } label: {
            Text("\(position) / \(entry.contexts.count) 条语境")
                .font(.callout.weight(.medium))
        }
        .menuStyle(.borderlessButton)
        .fixedSize()
        .accessibilityLabel("选择语境")
        .accessibilityValue("\(position) / \(entry.contexts.count)")
        .accessibilityIdentifier("corpus.contexts")
    }

    private func contextDetail(_ context: CorpusContext, expression: String) -> some View {
        VStack(alignment: .leading, spacing: 17) {
            if let sentence = context.sentence {
                Text(highlighted(sentence, expression: expression))
                    .font(.system(size: 20, design: .serif))
                    .lineSpacing(4)
                    .textSelection(.enabled)
                    .fixedSize(horizontal: false, vertical: true)
            } else {
                Text("没有保存原句")
                    .font(.callout)
                    .foregroundStyle(.secondary)
            }

            if !context.meanings.isEmpty {
                VStack(alignment: .leading, spacing: 7) {
                    Text("释义")
                        .font(.subheadline.weight(.semibold))
                        .foregroundStyle(.secondary)
                        .accessibilityAddTraits(.isHeader)
                    ForEach(context.meanings, id: \.self) { meaning in
                        Text(meaning)
                            .font(.body)
                            .lineSpacing(3)
                            .textSelection(.enabled)
                            .fixedSize(horizontal: false, vertical: true)
                    }
                }
                .padding(.leading, 12)
                .frame(maxWidth: .infinity, alignment: .leading)
                .overlay(alignment: .leading) {
                    Rectangle()
                        .fill(palette.selection)
                        .frame(width: 2)
                        .accessibilityHidden(true)
                }
            }

            Divider()

            let metadata = contextMetadata(context)
            if !metadata.isEmpty {
                Label(metadata, systemImage: "doc.text")
                    .font(.caption)
                    .foregroundStyle(.secondary)
                    .accessibilityIdentifier("corpus.contextMetadata")
            }

            revisitButtons(context)
        }
    }

    private func highlighted(_ sentence: String, expression: String) -> AttributedString {
        var text = AttributedString(sentence)
        let words = expression.split(whereSeparator: \.isWhitespace)
        let phrase = words.map { word in
            NSRegularExpression.escapedPattern(for: String(word))
                .replacingOccurrences(of: "’", with: "'")
                .replacingOccurrences(of: "'", with: "['’]", options: .literal)
        }.joined(separator: #"\s+"#)
        guard !phrase.isEmpty, let regex = try? NSRegularExpression(
            pattern: #"(?<![\p{L}\p{M}\p{N}])"# + phrase + #"(?![\p{L}\p{M}\p{N}])"#,
            options: .caseInsensitive
        ) else { return text }
        for match in regex.matches(in: sentence, range: NSRange(sentence.startIndex..., in: sentence)) {
            guard let range = Range(match.range, in: sentence),
                  let attributedRange = Range(range, in: text) else { continue }
            text[attributedRange].foregroundColor = palette.accent
            text[attributedRange].inlinePresentationIntent = .stronglyEmphasized
        }
        return text
    }

    private func revisitButtons(_ context: CorpusContext) -> some View {
        HStack(spacing: 14) {
            if let history = context.references.first(where: { if case .history = $0 { true } else { false } }) {
                Button {
                    onRevisit(history)
                } label: {
                    Label("重访历史", systemImage: "arrow.up.right")
                }
                .accessibilityIdentifier("corpus.revisitHistory")
            }
            if let collection = context.references.first(where: { if case .collection = $0 { true } else { false } }) {
                Button {
                    onRevisit(collection)
                } label: {
                    Label("重访收藏", systemImage: "arrow.up.right")
                }
                .accessibilityIdentifier("corpus.revisitCollection")
            }
        }
        .font(.callout.weight(.medium))
        .buttonStyle(.link)
        .tint(palette.accent)
    }

    private func contextTitle(_ context: CorpusContext) -> String {
        if let sentence = context.sentence {
            let oneLine = sentence.split(whereSeparator: \.isWhitespace).joined(separator: " ")
            let snippet = oneLine.count > 40 ? String(oneLine.prefix(40)) + "…" : oneLine
            return [snippet, context.sourceAppName].compactMap { $0 }.joined(separator: " · ")
        }
        let metadata = contextMetadata(context)
        return metadata.isEmpty ? "没有保存原句" : metadata
    }

    private func contextMetadata(_ context: CorpusContext) -> String {
        [context.sourceAppName, context.date?.formatted(corpusDateFormat)]
            .compactMap { $0 }
            .joined(separator: " · ")
    }
}

private struct CorpusPrimaryActionStyle: ButtonStyle {
    let fill: Color

    func makeBody(configuration: Configuration) -> some View {
        configuration.label
            .font(.callout.weight(.semibold))
            .foregroundStyle(.white)
            .padding(.horizontal, 11)
            .frame(height: 30)
            .background(fill.opacity(configuration.isPressed ? 0.78 : 1), in: RoundedRectangle(cornerRadius: 7))
    }
}

struct CorpusRepeatHintView: View {
    let hint: CorpusRepeatHint
    let onOpenCorpus: (UUID) -> Void

    var body: some View {
        HStack(alignment: .firstTextBaseline, spacing: 8) {
            Image(systemName: "clock.arrow.circlepath")
                .foregroundStyle(.secondary)
                .accessibilityHidden(true)
            Text("“\(hint.expression)”之前遇见过 \(hint.previousEncounterCount) 次。还记得它的意思吗？")
                .foregroundStyle(.secondary)
                .fixedSize(horizontal: false, vertical: true)
            Spacer(minLength: 0)
            Button("看语境") {
                onOpenCorpus(hint.id)
            }
            .buttonStyle(.link)
            .fixedSize()
            .accessibilityIdentifier("corpus.openFromHint")
        }
        .font(.callout)
        .padding(.horizontal, 11)
        .padding(.vertical, 8)
        .background(.primary.opacity(0.05), in: RoundedRectangle(cornerRadius: 8))
        .accessibilityIdentifier("corpus.repeatHint")
    }
}

private let corpusDateFormat = Date.FormatStyle()
    .year().month(.defaultDigits).day(.defaultDigits).hour().minute()
    .locale(Locale(identifier: "zh_CN"))

private extension CorpusFilter {
    var title: String {
        switch self {
        case .all: "全部"
        case .repeated: "多次遇见"
        case .collected: "已收藏"
        case .withContext: "有原句"
        }
    }
}
