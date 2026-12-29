import LingobarCore
import SwiftUI

/// Uncommitted text stays in memory until the learner explicitly saves or sends it.
struct StudyEntryDraft: Identifiable, Equatable {
    let id = UUID()
    var editingID: UUID?
    var fixedExpression = false
    var expression: String
    var note = ""
    var sentence: String
    var useOriginalForAI = false

    init(selection: String = "") {
        let input = selection.trimmingCharacters(in: .whitespacesAndNewlines)
        let wordCount = input.split(whereSeparator: \.isWhitespace).count
        let sentenceEnding = input.last.map { ".?!。？！".contains($0) } ?? false
        let isPassage = input.count > 100 || wordCount > 10 || input.contains("\n") || (sentenceEnding && wordCount >= 3)
        expression = isPassage ? "" : input
        sentence = isPassage ? input : ""
    }

    init(editing item: LingobarHubLibraryItem, fixedExpression: Bool) {
        editingID = item.id
        self.fixedExpression = fixedExpression
        expression = item.title
        note = item.note
        sentence = item.sourceText == item.title ? "" : item.sourceText
    }

    var title: String { expression.trimmingCharacters(in: .whitespacesAndNewlines) }
    var meaning: String { note.trimmingCharacters(in: .whitespacesAndNewlines) }
    var original: String { sentence.trimmingCharacters(in: .whitespacesAndNewlines) }
    var canCollect: Bool { !title.isEmpty && !meaning.isEmpty && title.count <= 160 && original.count <= 2000 && meaning.count <= 500 }
    var sendsOriginal: Bool { title.isEmpty || (useOriginalForAI && !original.isEmpty) }
    var textForAI: String { sendsOriginal ? original : title }
    var canMoveToSentence: Bool {
        !fixedExpression && original.isEmpty && title.split(whereSeparator: \.isWhitespace).count >= 3
    }

    mutating func moveToSentence() {
        guard canMoveToSentence else { return }
        sentence = title
        expression = ""
    }

    var phrase: SavedPhrase {
        SavedPhrase(
            title: title, note: meaning,
            type: title.range(of: #"\p{Han}"#, options: .regularExpression) != nil
                ? "文本" : ExpressionMatcher.isPattern(title) ? "句型"
                : (title.split(whereSeparator: \.isWhitespace).count > 1 ? "短语" : "英文"),
            sourceText: original.isEmpty ? title : original,
            sourceAppName: "手动添加", sourceActionTitle: "手动"
        )
    }
}

struct StudyEntrySheet: View {
    @ObservedObject var state: LingobarHubState
    @State var draft: StudyEntryDraft
    @State private var errorText: String?
    @FocusState private var focus: Field?
    private enum Field { case expression, meaning, sentence }

    var body: some View {
        VStack(alignment: .leading, spacing: 16) {
            HStack {
                Text(draft.editingID == nil ? "添加表达" : "编辑表达").font(.title2.bold())
                Spacer()
                Label("手动收藏仅存本机", systemImage: "lock")
                    .font(.callout)
                    .foregroundStyle(HubColor.secondaryText)
            }
            entryField(state.canRequestLanguageAction ? "表达或待改写的文字" : "英文表达",
                       placeholder: state.canRequestLanguageAction ? "例如  take a break，也可输入中文改写成英文" : "例如  take a break",
                       text: $draft.expression, field: .expression)
                .disabled(draft.fixedExpression)
            entryField("中文释义或笔记", placeholder: "例如  休息一下", text: $draft.note, field: .meaning)
            entryField("原句（可选）", placeholder: "保留完整原句，复习时可以填空或练习表达", text: $draft.sentence, field: .sentence)

            Group {
                if draft.title.count > 160 || draft.meaning.count > 500 || draft.original.count > 2000 {
                    Text("表达最多 160 字，笔记最多 500 字，原句最多 2,000 字。")
                        .foregroundStyle(HubColor.warn)
                } else if let errorText {
                    Text(errorText).foregroundStyle(HubColor.warn)
                } else if draft.fixedExpression {
                    Text("此表达已有关联练习。修改释义和原句会保留进度，其他表达请另建。")
                        .foregroundStyle(HubColor.secondaryText)
                } else if draft.canCollect {
                    Text("保存后，在收藏中点击「加入复习」即可练习。")
                        .foregroundStyle(HubColor.accentText)
                } else {
                    Text(!draft.original.isEmpty && draft.title.isEmpty
                        ? "已带入原句。请填入想记的词或短语，再写一句自己的理解。"
                        : "填写表达和释义即可收藏。不确定意思时，也可以先写一条笔记。")
                        .foregroundStyle(HubColor.secondaryText)
                }
            }
            .font(.callout)
            .frame(maxWidth: .infinity, alignment: .leading)
            .fixedSize(horizontal: false, vertical: true)

            if state.canRequestLanguageAction {
                Divider()
                VStack(alignment: .leading, spacing: 9) {
                    HStack(spacing: 8) {
                        Text("只把\(draft.sendsOriginal ? "原句" : "第一栏文字")发给 \(state.serviceHost)。笔记留在本机。")
                            .foregroundStyle(HubColor.secondaryText)
                            .fixedSize(horizontal: false, vertical: true)
                        Spacer(minLength: 0)
                        let both = !draft.original.isEmpty && !draft.title.isEmpty
                        Toggle("分析原句", isOn: $draft.useOriginalForAI)
                            .fixedSize()
                            .disabled(!both)
                            .opacity(both ? 1 : 0)
                            .accessibilityHidden(!both)
                            .accessibilityIdentifier("entry.useOriginal")
                    }
                    .font(.callout)
                    HStack(spacing: 8) {
                        ForEach([LanguageAction.nuance, .grammar, .translate, .rewrite], id: \.self) { action in
                            Button {
                                state.requestAction(action, for: draft)
                            } label: {
                                Label(action == .grammar ? "拆长句" : action.title, systemImage: action.symbol)
                                    .frame(maxWidth: .infinity)
                            }
                            .buttonStyle(.bordered)
                            .disabled(draft.textForAI.isEmpty || draft.textForAI.count > 2000 || !action.isAvailable(for: draft.textForAI))
                            .accessibilityIdentifier("entry.\(action.actionID)")
                        }
                    }
                }
            }

            Divider()
            HStack {
                Button("取消") { state.entryDraft = nil }
                    .keyboardShortcut(.cancelAction)
                Spacer()
                Button(draft.editingID == nil ? "保存到收藏" : "保存修改") {
                    if !state.collect(draft) { errorText = "未能保存。请检查内容是否重复或已被删除，再重试。" }
                }
                .keyboardShortcut(.defaultAction)
                .disabled(!draft.canCollect)
                .accessibilityIdentifier("entry.save")
            }
        }
        .padding(24)
        .frame(width: 488)
        .foregroundStyle(HubColor.primaryText)
        .background(HubColor.window)
        .environment(\.colorScheme, .dark)
        .onAppear { focus = draft.title.isEmpty ? .expression : .meaning }
        .onChange(of: draft.original.isEmpty || draft.title.isEmpty) { _, empty in
            if empty { draft.useOriginalForAI = false }
        }
    }

    private func entryField(_ title: String, placeholder: String, text: Binding<String>, field: Field) -> some View {
        VStack(alignment: .leading, spacing: 5) {
            HStack {
                Text(title).font(.headline)
                Spacer()
                if field == .expression, draft.canMoveToSentence {
                    Button("移到原句") {
                        draft.moveToSentence()
                        focus = .expression
                    }
                    .buttonStyle(.plain)
                    .foregroundStyle(HubColor.accentText)
                    .font(.callout)
                    .help("将整句话放到原句栏，再填写想记的表达。")
                    .accessibilityIdentifier("entry.moveToSentence")
                }
            }
            TextField(placeholder, text: text, axis: .vertical)
                .lineLimit(1...3)
                .textFieldStyle(.roundedBorder)
                .controlSize(.extraLarge)
                .font(.system(size: 15))
                .focused($focus, equals: field)
                .clipShape(.rect(cornerRadius: 8))
                .overlay {
                    RoundedRectangle(cornerRadius: 8)
                        .strokeBorder(focus == field ? HubColor.accent : HubColor.hairline)
                        .allowsHitTesting(false)
                }
                .frame(minHeight: 37)
                .accessibilityLabel(title)
                .accessibilityIdentifier("entry.\(field)")
        }
    }
}
