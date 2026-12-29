import Foundation
import LingobarCore

/// Hand-authored reading practice works before a provider is configured.
/// Each second example tests the same expression in a different situation.
extension StarterLesson {
    enum Track: String, CaseIterable, Identifiable {
        case everyday = "日常表达"
        case sentences = "长难句"
        case basics = "基础"

        var id: Self { self }
        var lessons: [StarterLesson] {
            switch self {
            case .everyday: StarterLesson.everyday
            case .sentences: StarterLesson.sentences
            case .basics: StarterLesson.examples
            }
        }
    }

    struct Practice: Equatable {
        let question: String
        let example: String
        let answer: String
        let core: String?

        init(_ question: String, _ example: String, _ answer: String, core: String? = nil) {
            self.question = question
            self.example = example
            self.answer = answer
            self.core = core
        }
    }

    private static let everyday: [Self] = [
        .init(expression: "count on", sentence: "I wouldn’t count on it.",
              meaning: "指望，依靠", translation: "我看悬，最好别指望这件事。",
              tip: "比 I’m not sure 多了一层提醒，建议对方另做打算。",
              practice: .init("同事问周五能否交付。这样回答，建议对方怎么安排？",
                              "Can I count on you to cover my shift?",
                              "你能替我值班吗？这里想确认能否依靠对方，并没有怀疑的语气。")),
        .init(expression: "get around to", sentence: "I never got around to replying.",
              meaning: "抽出时间做某事", translation: "我一直没顾上回复。",
              tip: "got 是 get 的过去式。to 后接名词或动词的 -ing 形式，语气里有一直拖着没做的意思。",
              practice: .init("这里说的是不会回复，还是一直没顾上？",
                              "Did you ever get around to fixing the door?",
                              "你后来抽空把门修好了吗？ever 在这里问那件搁置的事后来做了没有。")),
        .init(expression: "put off", sentence: "Can we put it off until Friday?",
              meaning: "把某事推迟", translation: "我们能把这件事推到周五吗？",
              tip: "put 和 off 合起来表示推迟。it 必须放在中间。换成名词也可以说 put off the meeting。",
              practice: .init("it 指会议。对方想取消会议，还是改时间？",
                              "We’ve already put it off twice.",
                              "我们已经推迟过两次了。这里的 put 是过去分词，写法不变。")),
        .init(expression: "for what it’s worth", sentence: "For what it’s worth, I agree with you.",
              meaning: "说说我的看法，供你参考", translation: "不知道有没有帮助，不过我赞同你的看法。",
              tip: "说话人放轻了提出意见的语气，后面的 agree 才是立场。",
              practice: .init("前半句是在谈价钱，还是在缓和语气？",
                              "For what it’s worth, the first version felt clearer.",
                              "说说我的感觉，第一版更清楚。这是一条委婉的反馈。"), kind: "常用语"),
        .init(expression: "I'm not sure", sentence: "I’m not sure that’s a good idea.",
              meaning: "我不太确定，也可委婉表示反对", translation: "我觉得这个主意可能不太合适。",
              tip: "在讨论提案时，这常是委婉的保留意见。语境不同，也可能只是还拿不准。",
              practice: .init("你刚提议周末上线。对方更可能是赞同，还是有顾虑？",
                              "I’m not sure what time the train leaves.",
                              "我不太清楚列车几点开。这里是缺少信息，没有反对的含义。"), kind: "常用语"),
        .init(expression: "pick up", sentence: "I’ll pick them up on my way home.",
              meaning: "顺路去接人或取东西", translation: "我回家路上顺便去接他们。",
              tip: "them 指人时通常译作接人，指包裹时则是取件。代词放在 pick 和 up 之间。",
              practice: .init("如果 them 指的是孩子，该怎么理解这句话？",
                              "I picked up a few phrases from podcasts.",
                              "我听播客学会了几个表达。这里是自然地学会，和接人不同。"))
    ]

    private static let sentences: [Self] = [
        .init(expression: "end up",
              sentence: "The update we were counting on to fix the issue ended up making it worse.",
              meaning: "结果却，最终做了某事", translation: "原本指望这次更新能解决问题，结果反而更糟了。",
              tip: "把 the update 放回 counting on 后面，就能读出原先的期待。ended up 后面才是结果，it 指问题。",
              practice: .init("这次更新实际带来了什么结果？哪一部分只是原先的期待？",
                              "The shortcut we took to save time ended up costing us an hour.",
                              "走近路本想省时间，结果多花了一小时。to save time 是目的，ended up 后面才是结果。",
                              core: "The update ended up making it worse.")),
        .init(expression: "It wasn’t until … that …",
              sentence: "It wasn’t until I tried to explain the problem to a colleague that I realized how little I understood it.",
              meaning: "直到……才……", translation: "直到试着向同事解释这个问题，我才发现自己对它知之甚少。",
              tip: "先读 I realized how little I understood it. 再看 until 后面的时间点。that 引出到那时才发生的事。",
              practice: .init("是先意识到自己没弄懂，还是先尝试向同事解释？",
                              "It wasn’t until we read the fine print that we noticed the fee.",
                              "直到读了小字条款，我们才注意到这笔费用。",
                              core: "I realized how little I understood it.")),
        .init(expression: "turn out",
              sentence: "What looked like a simple change at first turned out to be the hardest part of the project.",
              meaning: "结果是，后来发现", translation: "起初看似简单的改动，结果成了项目最难的部分。",
              tip: "把 What looked like a simple change at first 整体看成主语 the change，再读 turned out to be the hardest part。",
              practice: .init("哪一段相当于一个名词？最初的印象和结果差在哪？",
                              "What I thought was a typo turned out to be a real bug.",
                              "我以为是笔误，后来发现真是个程序错误。",
                              core: "The change turned out to be the hardest part.")),
        .init(expression: "count on",
              sentence: "Even if the team we’re counting on finishes early, we still need a week to test the changes.",
              meaning: "依靠，指望", translation: "即使我们指望的那个团队提前完工，我们仍需一周测试这些改动。",
              tip: "主句是 we still need a week to test the changes。we’re counting on 修饰 team。Even if 提出假设，没说他们真的提前完成了。",
              practice: .init("哪件事已经确定？提前完工是事实还是假设？",
                              "The person I was counting on to help had to leave early.",
                              "我原本指望来帮忙的人不得不提前离开。主句的动作是 had to leave。",
                              core: "Even if the team finishes early, we still need a week to test the changes.")),
        .init(expression: "not only … but also …",
              sentence: "The delay not only pushed back the launch but also gave us time to fix a problem we had missed.",
              meaning: "不仅……而且……", translation: "这次延误不仅推迟了发布，也给了我们时间修复之前漏掉的问题。",
              tip: "The delay 同时引出 pushed back 和 gave 两个动作。we had missed 修饰 problem。",
              practice: .init("把延误带来的两个结果各说一遍，哪一个是好处？",
                              "She not only found the error but also explained why it happened.",
                              "她不仅找到了错误，还解释了它发生的原因。两个动作共用主语 She。",
                              core: "The delay not only pushed back the launch but also gave us time."))
    ]
}
