import LingobarCore

/// Original lessons, available to every learner without a service account.
/// Reading an example doesn't create an encounter or a review record.
struct StarterLesson: Equatable {
    let expression: String
    let sentence: String
    let meaning: String
    let translation: String
    let tip: String
    var practice: Practice? = nil
    var kind = "短语"
    var source: String { practice == nil ? "入门例句" : "精读例句" }

    static let first = StarterLesson(
        expression: "set aside", sentence: "Maya set aside twenty minutes to read.",
        meaning: "留出（时间）", translation: "玛雅留出二十分钟来读书。",
        tip: "set aside 后面接时间，表示特意留出这段时间。"
    )

    static let examples: [StarterLesson] = [
        first,
        .init(expression: "take a break", sentence: "Let's take a break after lunch.",
              meaning: "休息一下", translation: "我们午饭后休息一下吧。",
              tip: "把 take a break 当成一个整体来记，动作是休息。"),
        .init(expression: "look for", sentence: "Can you help me look for my keys?",
              meaning: "寻找", translation: "你能帮我找找钥匙吗？",
              tip: "look for 说的是找的过程，find 说的是找到了。"),
        .init(expression: "on time", sentence: "The train arrived on time.",
              meaning: "准时", translation: "火车准时到达了。",
              tip: "on time 指按计划的时间，不早也不晚。"),
        .init(expression: "pick up", sentence: "I'll pick up the kids at four.",
              meaning: "去接（某人）", translation: "我四点去接孩子。",
              tip: "这里的 pick up 表示去接人。用代词时可以说 pick them up。"),
        .init(expression: "run out of", sentence: "We've run out of milk.",
              meaning: "用完，耗尽", translation: "我们的牛奶喝完了。",
              tip: "run out of 后面接用完的东西，例如 milk、time 或 money。"),
        .init(expression: "get ready", sentence: "It's time to get ready for school.",
              meaning: "做好准备", translation: "该准备去上学了。",
              tip: "get ready for 后面接要准备的事。试着把 school 换成 work。"),
        .init(expression: "set aside", sentence: "We set aside some money for repairs.",
              meaning: "预留（资金）", translation: "我们预留了一些维修费。",
              tip: "set aside 既能说留出时间，也能说预留一笔钱。")
    ]

    func phrase() -> SavedPhrase {
        let item = DefaultCollectionItem(title: expression, note: meaning,
                                         type: ExpressionMatcher.isPattern(expression) ? "句型" : kind)
        let result = LingobarResult(
            title: "翻译", shortcut: "", summary: translation,
            rows: [LingobarRow("通用", translation), LingobarRow("重点", tip)],
            sideTitle: "", chips: [], defaultCollectionItem: item
        )
        return SavedPhrase(
            title: expression, note: meaning, type: item.type, sourceText: sentence,
            sourceAppName: source, sourceAction: .translate, resultSnapshot: result
        )
    }
}
