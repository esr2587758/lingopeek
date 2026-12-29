import AppKit
import Foundation
import LingobarCore

private enum LingobarAICompletionResult: Sendable {
    case grammar(GrammarResult)
    case structured(StructuredLingobarResult)
}

struct LingobarFollowUpKey: Decodable, Equatable, Sendable {
    var term: String
    var zh: String
}

private struct LingobarFollowUpCompletion: Decodable, Sendable {
    var answer: String
    var key: LingobarFollowUpKey?

    enum CodingKeys: String, CodingKey {
        case answer
        case key
        case keyTerm
        case keyMeaning
    }

    init(answer: String, key: LingobarFollowUpKey?) {
        self.answer = answer
        self.key = key
    }

    init(from decoder: Decoder) throws {
        let container = try decoder.container(keyedBy: CodingKeys.self)
        self.answer = try container.decodeIfPresent(String.self, forKey: .answer) ?? ""
        if let key = try container.decodeIfPresent(LingobarFollowUpKey.self, forKey: .key),
           !key.term.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty {
            self.key = key
        } else if let term = try container.decodeIfPresent(String.self, forKey: .keyTerm),
                  let meaning = try container.decodeIfPresent(String.self, forKey: .keyMeaning),
                  !term.isEmpty {
            self.key = LingobarFollowUpKey(term: term, zh: meaning)
        } else {
            self.key = nil
        }
    }
}

private struct LingobarFollowUpAnchor: Sendable {
    var mode: LingobarMode
    var actionTitle: String
    var sourceText: String
    var resultTitle: String
    var resultSummary: String
    var resultRows: [LingobarRow]
}

private struct LingobarFollowUpContextSnapshot: Sendable {
    var anchor: LingobarFollowUpAnchor?
    var conversation: [LingobarFollowUpConversationTurn]
}

struct LingobarFollowUpExchange: Identifiable, Equatable, Sendable {
    var id: UUID
    var question: String
    var answer: String
    var key: LingobarFollowUpKey?
    var isLoading: Bool
    var isSuccessful = false

    init(
        id: UUID = UUID(),
        question: String,
        answer: String = "",
        key: LingobarFollowUpKey? = nil,
        isLoading: Bool = false
    ) {
        self.id = id
        self.question = question
        self.answer = answer
        self.key = key
        self.isLoading = isLoading
    }
}

private struct LingobarFollowUpConversationTurn: Sendable {
    var question: String
    var answer: String
}

private enum LingobarFollowUpCompletionDecoder {
    static func decode(
        aiClient: OpenAICompatibleClient,
        context: LingobarFollowUpContextSnapshot,
        question: String
    ) async throws -> LingobarFollowUpCompletion {
        let completion = try await aiClient.complete(
            system: systemPrompt(context: context),
            user: userPrompt(context: context, question: question),
            maxTokens: 900
        )
        let json = try StructuredJSONExtractor.extractObject(from: completion)
        let decoded = try JSONDecoder().decode(LingobarFollowUpCompletion.self, from: Data(json.utf8))
        guard !decoded.answer.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty else {
            throw OpenAICompatibleError.emptyCompletion
        }
        return decoded
    }

    private static func systemPrompt(context: LingobarFollowUpContextSnapshot) -> String {
        """
        You are Lingobar's follow-up chatbot for quick English-learning questions.
        The UI language is Simplified Chinese. Answer the user's follow-up directly and concisely.
        \(context.anchor == nil ? "Answer the question using this conversation." : "Use the provided Lingobar context as the main evidence. Do not invent a new source sentence.")
        Use previous follow-up turns as conversation memory when the latest question refers to prior answers, wording, examples, or explanations.
        Keep the answer practical: 2-5 short paragraphs or bullets, no long essay. Do not use Markdown formatting markers such as ** or backticks.
        Return ONLY JSON with this schema:
        {"answer":"简体中文回答，可少量包含英文术语","key":{"term":"one useful English expression, or empty string","zh":"简短中文释义"}}
        If there is no useful key expression, return "key": null.
        """
    }

    private static func userPrompt(context: LingobarFollowUpContextSnapshot, question: String) -> String {
        if context.anchor == nil, context.conversation.isEmpty {
            return question
        }

        let conversationText = context.conversation
            .enumerated()
            .map { index, turn in
                """
                Turn \(index + 1)
                User: \(turn.question)
                Lingobar: \(turn.answer)
                """
            }
            .joined(separator: "\n\n")
        var prompt = """
        Follow-up question:
        \(question)
        """
        if let anchor = context.anchor {
            let rowText = anchor.resultRows.prefix(6)
                .map { "- \($0.label): \($0.value)" }
                .joined(separator: "\n")
            prompt += """


            Anchored context: on
            Mode: \(anchor.mode.rawValue)
            Current action: \(anchor.actionTitle)
            Source text:
            \(anchor.sourceText)

            Current result title: \(anchor.resultTitle)
            Current result summary:
            \(anchor.resultSummary)

            Current result rows:
            \(rowText.isEmpty ? "(none)" : rowText)
            """
        }
        if !conversationText.isEmpty {
            prompt += "\n\nPrevious follow-up turns:\n\(conversationText)"
        }
        return prompt
    }
}

private struct GrammarRequestKey: Hashable {
    var sourceText: String
    var baseURLString: String
    var model: String
}

private enum LingobarAICompletionDecoder {
    typealias GrammarSpineHandler = @Sendable (GrammarResult) async -> Void

    static func decode(
        action: LanguageAction,
        aiClient: OpenAICompatibleClient,
        system: String,
        user: String
    ) async throws -> LingobarAICompletionResult {
        if action == .grammar {
            let completion = try await aiClient.complete(system: system, user: user)
            let json = try StructuredJSONExtractor.extractObject(from: completion)
            guard let data = json.data(using: .utf8) else {
                throw DecodingError.dataCorrupted(.init(codingPath: [], debugDescription: "AI response is not UTF-8"))
            }
            return .grammar(try JSONDecoder().decode(GrammarResult.self, from: data))
        }
        return .structured(try await decodeStructured(action: action, aiClient: aiClient, system: system, user: user))
    }

    static func decodeCustom(
        aiClient: OpenAICompatibleClient,
        system: String,
        user: String
    ) async throws -> LingobarAICompletionResult {
        .structured(try await decodeStructured(action: nil, aiClient: aiClient, system: system, user: user))
    }

    static func decodeGrammar(
        aiClient: OpenAICompatibleClient,
        user: String,
        onSpine: GrammarSpineHandler? = nil
    ) async throws -> GrammarResult {
        var spine = try await decodeGrammarSpine(aiClient: aiClient, user: user)
        try Task.checkCancellation()
        spine.sourceSentence = user
        if spine.chineseMeaning.isEmpty {
            spine.chineseMeaning = "中文释义暂缺。"
        }
        spine.chunks = GrammarResult.normalizedChunks(spine.chunks, in: spine.sourceSentence)
        let partial = makePartialGrammar(from: spine)
        if let onSpine {
            await onSpine(partial)
        }

        try Task.checkCancellation()
        let canonical = try canonicalParseJSON(from: spine)
        async let tokens = decodeObject(
            GrammarTokensCompletion.self,
            aiClient: aiClient,
            system: grammarTokensPrompt(canonical: canonical),
            user: "Return the requested JSON now.",
            maxTokens: 1000
        )
        async let dependenciesTree = decodeObject(
            GrammarDependenciesTreeCompletion.self,
            aiClient: aiClient,
            system: grammarDependenciesTreePrompt(canonical: canonical),
            user: "Return the requested JSON now.",
            maxTokens: 1000
        )
        async let trunkOrder = decodeObject(
            GrammarTrunkOrderCompletion.self,
            aiClient: aiClient,
            system: grammarTrunkOrderPrompt(canonical: canonical),
            user: "Return the requested JSON now.",
            maxTokens: 1000
        )
        async let tenseVoice = decodeObject(
            GrammarTenseVoiceCompletion.self,
            aiClient: aiClient,
            system: grammarTenseVoicePrompt(canonical: canonical),
            user: "Return the requested JSON now.",
            maxTokens: 900
        )
        async let knowledge = decodeObject(
            GrammarKnowledgeCompletion.self,
            aiClient: aiClient,
            system: grammarKnowledgePrompt(canonical: canonical),
            user: "Return the requested JSON now.",
            maxTokens: 1300
        )

        return try await makeGrammarResult(
            spine: spine,
            tokens: tokens,
            dependenciesTree: dependenciesTree,
            trunkOrder: trunkOrder,
            tenseVoice: tenseVoice,
            knowledge: knowledge
        )
    }

    private static func decodeGrammarSpine(
        aiClient: OpenAICompatibleClient,
        user: String
    ) async throws -> GrammarSpineCompletion {
        let spine = try await decodeObject(
            GrammarSpineCompletion.self,
            aiClient: aiClient,
            system: grammarSpinePrompt(),
            user: user,
            maxTokens: 1200
        )
        guard spine.chunks.contains(where: { !$0.text.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty }) else {
            throw OpenAICompatibleError.invalidResponse
        }
        return spine
    }

    private static func decodeObject<T: Decodable>(
        _ type: T.Type,
        aiClient: OpenAICompatibleClient,
        system: String,
        user: String,
        maxTokens: Int = 4096
    ) async throws -> T {
        for attempt in 0..<2 {
            try Task.checkCancellation()
            let retrySuffix = """

            Previous response was not valid for the requested schema. Return ONLY one valid JSON object now.
            """
            let request = attempt == 0 ? user : user + retrySuffix
            // Retry only malformed model output, never transport, API, or envelope failures.
            let completion = try await aiClient.complete(system: system, user: request, maxTokens: maxTokens)
            try Task.checkCancellation()
            do {
                let json = try StructuredJSONExtractor.extractObject(from: completion)
                return try JSONDecoder().decode(type, from: Data(json.utf8))
            } catch is DecodingError where attempt == 0 {
                try await Task.sleep(for: .milliseconds(200))
            }
        }
        throw OpenAICompatibleError.invalidResponse
    }

    private static func decodeStructured(
        action: LanguageAction?,
        aiClient: OpenAICompatibleClient,
        system: String,
        user: String
    ) async throws -> StructuredLingobarResult {
        let result = try await decodeObject(
            StructuredLingobarResult.self, aiClient: aiClient, system: system, user: user
        )
        try validateStructuredResult(result, action: action)
        return result
    }

    private static func validateStructuredResult(_ result: StructuredLingobarResult, action: LanguageAction?) throws {
        guard !result.summary.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty else {
            throw OpenAICompatibleError.emptyCompletion
        }
        if action == .nuance && !result.rows.contains(where: {
            !$0.value.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty && $0.value != result.summary
        }) {
            throw DecodingError.dataCorrupted(.init(codingPath: [], debugDescription: "Missing usage explanation."))
        }
        guard action == .rewrite else { return }

        let values = [result.summary, result.defaultCollectionItem.title] + result.rows.map(\.value)
        guard values.contains(where: containsCJKCharacters) else {
            return
        }

        throw DecodingError.dataCorrupted(
            .init(
                codingPath: [],
                debugDescription: "Rewrite response values must be English-only."
            )
        )
    }

    private static func containsCJKCharacters(_ text: String) -> Bool {
        text.unicodeScalars.contains { scalar in
            (0x4E00...0x9FFF).contains(Int(scalar.value))
        }
    }

    private static func makePartialGrammar(from spine: GrammarSpineCompletion) -> GrammarResult {
        let sourceSentence = spine.sourceSentence.isEmpty ? "" : spine.sourceSentence
        return GrammarResult(
            title: spine.title,
            sourceSentence: sourceSentence,
            chineseMeaning: spine.chineseMeaning,
            analysisScopeNote: spine.analysisScopeNote,
            chunks: spine.chunks,
            dependencies: [],
            tree: GrammarTreeNode(
                label: "主句",
                role: .predicate,
                text: sourceSentence,
                children: spine.chunks.map { GrammarTreeNode(label: $0.label, role: $0.role, text: $0.text) }
            ),
            // The first pass includes embedded clauses. Concatenating every
            // subject and verb here would briefly show the wrong main clause.
            trunk: GrammarTrunk(core: [], dropped: [], coreZh: ""),
            tenseVoice: [],
            wordOrder: GrammarWordOrder(
                en: spine.chunks.enumerated().map { index, chunk in
                    GrammarOrderSegment(id: index + 1, text: chunk.text, role: chunk.role, zhPos: index + 1)
                },
                zhOrder: spine.chunks.indices.map { $0 + 1 },
                zhText: spine.chunks.map(\.label),
                note: "正在补全语序对照。"
            ),
            pattern: spine.pattern,
            collocations: [],
            phrases: [],
            grammarPoints: [],
            defaultCollectionItem: spine.defaultCollectionItem
        )
    }

    private static func makeGrammarResult(
        spine: GrammarSpineCompletion,
        tokens: GrammarTokensCompletion,
        dependenciesTree: GrammarDependenciesTreeCompletion,
        trunkOrder: GrammarTrunkOrderCompletion,
        tenseVoice: GrammarTenseVoiceCompletion,
        knowledge: GrammarKnowledgeCompletion
    ) -> GrammarResult {
        let tokensByID = tokens.chunks.reduce(into: [String: [GrammarToken]]()) { partial, item in
            partial[item.id] = item.tokens
        }
        let chunks = spine.chunks.map { chunk in
            GrammarChunk(
                id: chunk.id,
                role: chunk.role,
                text: chunk.text,
                label: chunk.label,
                note: chunk.note,
                tokens: tokensByID[chunk.id] ?? chunk.tokens
            )
        }

        return GrammarResult(
            title: spine.title,
            sourceSentence: spine.sourceSentence,
            chineseMeaning: spine.chineseMeaning,
            analysisScopeNote: spine.analysisScopeNote,
            chunks: chunks,
            dependencies: dependenciesTree.dependencies,
            tree: dependenciesTree.tree,
            trunk: trunkOrder.trunk,
            tenseVoice: tenseVoice.tenseVoice,
            wordOrder: trunkOrder.wordOrder,
            pattern: spine.pattern,
            collocations: knowledge.collocations,
            phrases: knowledge.phrases,
            grammarPoints: knowledge.grammarPoints,
            defaultCollectionItem: spine.defaultCollectionItem
        )
    }

    private static func canonicalParseJSON(from spine: GrammarSpineCompletion) throws -> String {
        let payload = GrammarCanonicalParse(
            sourceSentence: spine.sourceSentence,
            chunks: spine.chunks.map {
                GrammarCanonicalChunk(id: $0.id, role: $0.role, text: $0.text, label: $0.label, note: $0.note)
            },
            pattern: spine.pattern
        )
        let data = try JSONEncoder().encode(payload)
        return String(decoding: data, as: UTF8.self)
    }

    private static func grammarSpinePrompt() -> String {
        """
        You are Lingobar, a concise bilingual English grammar engine.
        The UI language is Simplified Chinese. Return ONLY valid JSON.
        Analyze the user's English sentence. Do not analyze Chinese or mixed-language text.
        Use only role values: subject, predicate, object, attr, adv, appos, conj.
        Return keys: title, sourceSentence, chineseMeaning, analysisScopeNote, chunks, pattern, defaultCollectionItem.
        chunks must be 5-10 flat, non-overlapping phrase-level items with id, role, text, label, note only. Do not include tokens.
        Chunks must follow the source sentence order and must not repeat text.
        Do not include both a parent clause and its child subject/predicate/object chunks in chunks.
        For long adverbial, participial, relative, appositive, or object clauses, prefer smaller internal chunks such as connector, clause subject, clause predicate, clause object/complement, and short modifiers.
        Keep each chunk under 10 English words when possible.
        Keep Chinese explanations short.
        pattern has en and zh. defaultCollectionItem has title, note, type, and type must be 句型.
        Pick ONE reusable frame from the source. Keep the fixed English words in their original order.
        Use … for open slots, e.g. "It wasn't until … that …". Give the Chinese sense in zh.
        When a relative clause omits a pronoun, explain the missing link in the chunk note.
        """
    }

    private static func grammarTokensPrompt(canonical: String) -> String {
        """
        You are Lingobar. The UI language is Simplified Chinese. Return ONLY valid JSON.
        Use this canonical parse exactly; do not rename chunk ids or change chunk text:
        \(canonical)

        Return key: chunks.
        For each canonical chunk, return { "id": "...", "tokens": [...] }.
        tokens are important words or short phrases with w, pos, infl. Keep token lists concise.
        pos must be readable to Chinese learners; do not return bare abbreviations like adv or prep without a Chinese note.
        """
    }

    private static func grammarDependenciesTreePrompt(canonical: String) -> String {
        """
        You are Lingobar. The UI language is Simplified Chinese. Return ONLY valid JSON.
        Use this canonical parse exactly; do not rename chunk ids or change chunk text:
        \(canonical)

        Return keys: dependencies, tree.
        dependencies must be objects only: { "from": "<chunk id>", "to": "<chunk id>", "label": "主谓" }.
        Do not use tuple arrays for dependencies. Reference canonical chunk ids only and use labels such as 主谓, 动宾, 修饰, 同位, 连接.
        tree is a compact nested clause tree with label, role, text, children.
        tree labels must be readable to Chinese learners. Prefer Chinese labels such as 主句, 状语短语, 连接词; if using abbreviations such as S, NP, VP, AdvP, or ConjP, append Chinese in the same label, for example "AdvP（状语短语）".
        """
    }

    private static func grammarTrunkOrderPrompt(canonical: String) -> String {
        """
        You are Lingobar. The UI language is Simplified Chinese. Return ONLY valid JSON.
        Use this canonical parse exactly; do not rename chunk ids or change chunk text:
        \(canonical)

        Return keys: trunk, wordOrder.
        trunk has core[{w,role}], dropped[string], coreZh. dropped must contain strings only.
        Build a short but truthful main clause for an intermediate reader. Each w must be an exact
        contiguous span copied from the source, in source order. Keep multiword verbs, negation,
        modality, meaning-changing conditions and essential complements. Exclude subjects and verbs
        of inserted relative clauses. coreZh translates only that core, not the whole original.
        Each dropped item restores one contiguous original span in reading order, followed by a
        short Chinese explanation in full-width parentheses naming its attachment and function,
        for example "we were counting on to fix the issue（修饰 the update，说明原本的期待）".
        Use only spans actually present. No paraphrases, invented text, overlaps or ellipses.
        wordOrder has en[{id,text,role,zhPos,moved}], zhOrder, zhText, note. id and zhPos must be JSON integers, not strings.
        zhOrder must be an integer array. zhText must be a string array, not one joined string.
        Keep Chinese explanations short.
        """
    }

    private static func grammarTenseVoicePrompt(canonical: String) -> String {
        """
        You are Lingobar. The UI language is Simplified Chinese. Return ONLY valid JSON.
        Use this canonical parse exactly:
        \(canonical)

        Return key: tenseVoice.
        Include 2-4 items. Each item has scope, verb, tense, aspect, voice, mood, why, svo{agent,action,receiver}.
        tense, aspect, voice, and mood must be readable to Chinese learners. Prefer Chinese; if using English terms such as past, simple, active, indicative, progressive, or non-finite, append Chinese in the same field.
        Keep why short and do not invent tense points absent from the sentence.
        """
    }

    private static func grammarKnowledgePrompt(canonical: String) -> String {
        """
        You are Lingobar. The UI language is Simplified Chinese. Return ONLY valid JSON.
        Use this canonical parse exactly:
        \(canonical)

        Return keys: collocations, phrases, grammarPoints.
        These items are shared below every grammar visualization tab; choose sentence-specific learning points that help in annotated, dependency, tree, trunk, tense, and word-order views.
        collocations: 2-4 items with phrase, pos, zh, note, example.
        collocations.pos must not be a bare abbreviation. Use Chinese or abbreviation plus Chinese, for example "v. phr.（动词短语）", "prep（介词）", or "adv（副词/状语）".
        phrases: 3-6 items with en, zh.
        grammarPoints: 3-5 items with tag, title, body.
        Keep every Chinese explanation concise.
        """
    }
}

private extension KeyedDecodingContainer {
    func decodeLossyStringIfPresent(forKey key: Key) throws -> String? {
        if let value = try? decodeIfPresent(String.self, forKey: key) {
            return value
        }
        if let value = try? decodeIfPresent(Int.self, forKey: key) {
            return String(value)
        }
        if let value = try? decodeIfPresent(Double.self, forKey: key) {
            return String(value)
        }
        return nil
    }
}

private struct GrammarSpineCompletion: Decodable, Sendable {
    var title: String
    var sourceSentence: String
    var chineseMeaning: String
    var analysisScopeNote: String
    var chunks: [GrammarChunk]
    var pattern: GrammarPattern
    var defaultCollectionItem: DefaultCollectionItem

    enum CodingKeys: String, CodingKey {
        case title
        case sourceSentence
        case chineseMeaning
        case analysisScopeNote
        case chunks
        case pattern
        case defaultCollectionItem
    }

    init(from decoder: Decoder) throws {
        let container = try decoder.container(keyedBy: CodingKeys.self)
        let pattern = try container.decodeIfPresent(GrammarPattern.self, forKey: .pattern)
            ?? GrammarPattern(en: "", zh: "")
        self.title = try container.decodeIfPresent(String.self, forKey: .title) ?? "语法解析"
        self.sourceSentence = try container.decodeIfPresent(String.self, forKey: .sourceSentence) ?? ""
        self.chineseMeaning = try container.decodeIfPresent(String.self, forKey: .chineseMeaning) ?? ""
        self.analysisScopeNote = try container.decodeIfPresent(String.self, forKey: .analysisScopeNote) ?? ""
        self.chunks = try container.decodeIfPresent([GrammarChunk].self, forKey: .chunks) ?? []
        self.pattern = pattern
        self.defaultCollectionItem = try container.decodeIfPresent(DefaultCollectionItem.self, forKey: .defaultCollectionItem)
            ?? DefaultCollectionItem(title: pattern.en, note: pattern.zh, type: "句型")
    }
}

private struct GrammarTokensCompletion: Decodable, Sendable {
    var chunks: [ChunkTokens]

    enum CodingKeys: String, CodingKey {
        case chunks
    }

    init(from decoder: Decoder) throws {
        let container = try decoder.container(keyedBy: CodingKeys.self)
        self.chunks = try container.decodeIfPresent([ChunkTokens].self, forKey: .chunks) ?? []
    }

    struct ChunkTokens: Decodable, Sendable {
        var id: String
        var tokens: [GrammarToken]

        enum CodingKeys: String, CodingKey {
            case id
            case tokens
        }

        init(from decoder: Decoder) throws {
            let container = try decoder.container(keyedBy: CodingKeys.self)
            self.id = try container.decodeLossyStringIfPresent(forKey: .id) ?? ""
            self.tokens = try container.decodeIfPresent([GrammarToken].self, forKey: .tokens) ?? []
        }
    }
}

private struct GrammarDependenciesTreeCompletion: Decodable, Sendable {
    var dependencies: [GrammarDependency]
    var tree: GrammarTreeNode

    enum CodingKeys: String, CodingKey {
        case dependencies
        case tree
    }

    init(from decoder: Decoder) throws {
        let container = try decoder.container(keyedBy: CodingKeys.self)
        self.dependencies = try container.decodeIfPresent([GrammarDependency].self, forKey: .dependencies) ?? []
        self.tree = try container.decodeIfPresent(GrammarTreeNode.self, forKey: .tree)
            ?? GrammarTreeNode(label: "主句", role: .predicate, text: "")
    }
}

private struct GrammarTrunkOrderCompletion: Decodable, Sendable {
    var trunk: GrammarTrunk
    var wordOrder: GrammarWordOrder

    enum CodingKeys: String, CodingKey {
        case trunk
        case wordOrder
    }

    init(from decoder: Decoder) throws {
        let container = try decoder.container(keyedBy: CodingKeys.self)
        self.trunk = try container.decodeIfPresent(GrammarTrunk.self, forKey: .trunk)
            ?? GrammarTrunk(core: [], dropped: [], coreZh: "")
        self.wordOrder = try container.decodeIfPresent(GrammarWordOrder.self, forKey: .wordOrder)
            ?? GrammarWordOrder(en: [], zhOrder: [], zhText: [], note: "")
    }
}

private struct GrammarTenseVoiceCompletion: Decodable, Sendable {
    var tenseVoice: [GrammarTenseClause]

    enum CodingKeys: String, CodingKey {
        case tenseVoice
    }

    init(from decoder: Decoder) throws {
        let container = try decoder.container(keyedBy: CodingKeys.self)
        self.tenseVoice = try container.decodeIfPresent([GrammarTenseClause].self, forKey: .tenseVoice) ?? []
    }
}

private struct GrammarKnowledgeCompletion: Decodable, Sendable {
    var collocations: [GrammarCollocation]
    var phrases: [GrammarPhrase]
    var grammarPoints: [GrammarPoint]

    enum CodingKeys: String, CodingKey {
        case collocations
        case phrases
        case grammarPoints
    }

    init(from decoder: Decoder) throws {
        let container = try decoder.container(keyedBy: CodingKeys.self)
        self.collocations = try container.decodeIfPresent([GrammarCollocation].self, forKey: .collocations) ?? []
        self.phrases = try container.decodeIfPresent([GrammarPhrase].self, forKey: .phrases) ?? []
        self.grammarPoints = try container.decodeIfPresent([GrammarPoint].self, forKey: .grammarPoints) ?? []
    }
}

private struct GrammarCanonicalParse: Encodable {
    var sourceSentence: String
    var chunks: [GrammarCanonicalChunk]
    var pattern: GrammarPattern
}

private struct GrammarCanonicalChunk: Encodable {
    var id: String
    var role: GrammarRole
    var text: String
    var label: String
    var note: String
}

@MainActor
final class LingobarViewModel: ObservableObject {
    private static let defaultExampleSelection = "any sentence can become a small object for translation, parsing, memory, and expression."

    @Published var mode: LingobarMode = .selection
    @Published var action: LingobarActionDescriptor = LingobarActionDescriptor(builtInAction: .translate)
    @Published private(set) var selectedText = defaultExampleSelection
    @Published var inputText = "" {
        didSet {
            if mode == .input, inputText != oldValue, showsResult {
                invalidateEditedResult()
            }
        }
    }
    @Published var result: LingobarResult
    @Published var grammarResult: GrammarResult?
    @Published var savedPhrases: [SavedPhrase]
    @Published private(set) var familiarRewrite: FamiliarRewrite?
    private var rewriteMatchTask: Task<Void, Never>?
    @Published var status = "Ready"
    @Published var isLoading = false
    @Published var showsResult = false
    @Published var isPinned = false
    @Published var selectionSource = "当前 App"
    @Published var setupGateStatus = AppSettings.setupGateStatus
    @Published var loadingStartedAt: Date?
    @Published private(set) var resultIssue: ResultIssue?
    var isResultStale: Bool { resultIssue?.isStale == true }
    var usesCompactRecoveryPanel: Bool {
        showsResult && resultIssue != nil && (mode == .input || (mode == .selection && grammarResult == nil))
    }
    @Published var recentCollectedPhraseID: UUID?
    @Published private(set) var saveFailureMessage: String?
    @Published private(set) var learningRepeatHint: CorpusRepeatHint?
    @Published var isFollowUpOpen = false
    @Published private(set) var isFollowUpContextAnchored = true
    @Published var followUpDraft = ""
    @Published private(set) var followUpThread: [LingobarFollowUpExchange] = []
    @Published var isFollowUpLoading = false
    @Published private(set) var sharedLearningInsights: LingobarLearningInsights = .empty
    var onLayoutChanged: (() -> Void)?

    @Published var actions: [LingobarActionDescriptor] = AppSettings.actionDescriptors
    private let store: PhraseStore
    private let historyStore: LingobarHistoryStore
    private let learningLookupStore: CorpusLookupStore?
    private let pasteboard: NSPasteboard
    private let pronunciation: PronunciationPlayer
    private let playbackID = UUID()
    private let makeAIClient: @MainActor () -> OpenAICompatibleClient?
    private var pendingLearningEncounter: UUID?
    private var recordsCurrentRequest = false
    private var privateActionIDs: Set<String> = []
    private var currentHistoryRecord: LingobarHistoryRecord?
    @Published private var activeResultSnapshots: [String: LingobarStoredResultSnapshot] = [:] {
        didSet { if activeResultSnapshots.isEmpty { privateActionIDs.removeAll() } }
    }
    private var activeAIRequestID = UUID()
    private var completionTask: Task<LingobarAICompletionResult, Error>?
    private var grammarResultCache: [GrammarRequestKey: GrammarResult] = [:]
    private var grammarCacheKeys: [GrammarRequestKey] = []
    private var grammarRequests: [GrammarRequestKey: Task<GrammarResult, Error>] = [:]
    private let grammarCacheLimit = 6
    private var activeFollowUpRequestID = UUID()
    private var activeFollowUpExchangeID: UUID?
    private var followUpRequestTask: Task<Void, Never>?
    private var followUpRevealTask: Task<Void, Never>?

    init(
        store: PhraseStore = AppSettings.makePhraseStore(),
        historyStore: LingobarHistoryStore = AppSettings.makeHistoryStore(),
        learningLookupStore: CorpusLookupStore? = nil,
        pasteboard: NSPasteboard = AppSettings.actionPasteboard,
        pronunciation: PronunciationPlayer = .shared,
        makeAIClient: @escaping @MainActor () -> OpenAICompatibleClient? = AppSettings.makeAIClient
    ) {
        self.store = store
        self.historyStore = historyStore
        self.learningLookupStore = learningLookupStore
        self.pasteboard = pasteboard
        self.pronunciation = pronunciation
        self.makeAIClient = makeAIClient
        self.savedPhrases = (try? store.load()) ?? []

        self.result = LingobarViewModel.pendingResult(
            for: LingobarActionDescriptor(builtInAction: .translate),
            actionDescriptors: AppSettings.actionDescriptors
        )
    }

    func present(
        selection: String?,
        sourceAppName: String = "当前 App",
        requestedActionID: String? = nil,
        recordsLearningEncounter: Bool = true,
        prefillsClipboard: Bool = true
    ) {
        invalidateAIRequest()
        beginLearningEncounter(recordsLearningEncounter && selection != nil)
        actions = AppSettings.actionDescriptors
        currentHistoryRecord = nil
        activeResultSnapshots = [:]
        resetCollectionFeedback()
        resultIssue = nil
        resetSharedLearningInsights()
        resetFollowUpSession(sendsLayoutChange: false)

        if let selection, !selection.isEmpty {
            mode = .selection
            selectionSource = sourceAppName
            selectedText = selection
            action = requestedActionID.flatMap(actionDescriptor(for:)) ?? configuredDefaultSelectionAction(for: selection)
            result = pendingResult(for: action)
            grammarResult = nil
            showsResult = true
            loadingStartedAt = nil
            onLayoutChanged?()
            guard action.isAvailable(for: activeText) else {
                showUnavailableAction(action)
                return
            }
            runAIIfAvailable(for: action, text: activeText)
        } else {
            mode = .input
            action = actionDescriptor(for: requestedActionID ?? LanguageAction.rewrite.actionID)
                ?? LingobarActionDescriptor(builtInAction: .rewrite)
            showsResult = false
            inputText = prefillsClipboard && AppSettings.autoReadClipboard ? clipboardText() : ""
            result = pendingResult(for: action)
            grammarResult = nil
            status = "AI 就绪"
            loadingStartedAt = nil
            onLayoutChanged?()
        }
    }

    func presentInputMode(reusingVisibleSession: Bool = false) {
        if reusingVisibleSession, mode == .input { return }
        isPinned = false
        present(selection: nil, sourceAppName: "输入模式", requestedActionID: LanguageAction.rewrite.actionID)
    }

    var keepsCurrentSessionOnSelectionChange: Bool {
        if mode == .launcher { return false }
        return isPinned || isLoading || isFollowUpOpen || isFollowUpLoading || !followUpDraft.isEmpty ||
            (mode == .input && (!inputText.isEmpty || showsResult))
    }

    func presentSelectionLauncher(selection: String, sourceAppName: String = "当前 App") {
        invalidateAIRequest()
        beginLearningEncounter(true)
        actions = AppSettings.actionDescriptors
        currentHistoryRecord = nil
        activeResultSnapshots = [:]
        resetCollectionFeedback()
        resultIssue = nil
        resetSharedLearningInsights()
        resetFollowUpSession(sendsLayoutChange: false)
        mode = .launcher
        selectionSource = sourceAppName
        selectedText = selection
        showsResult = false
        status = "选择动作"
        onLayoutChanged?()
    }

    func presentRecentSelectionHistoryOrExample(sourceAppName: String = "Lingobar") {
        actions = AppSettings.actionDescriptors
        if let record = recentSelectionHistoryRecord() {
            let snapshot = record.storedSnapshot(for: record.actionID)
                ?? LingobarStoredResultSnapshot(result: record.resultSnapshot)
            presentSnapshot(
                sourceText: record.sourceText,
                sourceAppName: record.sourceAppName,
                sourceAction: record.action,
                sourceActionID: record.actionID,
                sourceActionTitle: record.actionTitle,
                resultSnapshot: snapshot.result,
                grammarSnapshot: snapshot.grammarResult,
                resultSnapshots: record.resultSnapshots
            )
            currentHistoryRecord = record
            status = "最近选择历史"
            return
        }

        present(
            selection: Self.defaultExampleSelection,
            sourceAppName: sourceAppName,
            requestedActionID: AppSettings.defaultEnglishActionID,
            recordsLearningEncounter: false
        )
        status = "示例文本"
    }

    var launcherActions: [LingobarActionDescriptor] {
        var quick = Array(actions.filter(\.isResultProducing).prefix(5))
        // Keep the five-button launcher. Existing custom orders take priority.
        if actions.map(\.id) == LingobarSettingsSnapshot.defaultActionOrder.map(\.actionID),
           let index = quick.firstIndex(where: { $0.builtInAction == .examples }),
           let nuance = actions.first(where: { $0.builtInAction == .nuance }) {
            quick[index] = nuance
        }
        return quick
    }

    func openFromLauncher(_ descriptor: LingobarActionDescriptor) {
        mode = .selection
        action = descriptor
        result = pendingResult(for: descriptor)
        grammarResult = nil
        showsResult = true
        resultIssue = nil
        onLayoutChanged?()
        guard descriptor.isAvailable(for: activeText) else {
            showUnavailableAction(descriptor)
            return
        }
        runAIIfAvailable(for: descriptor, text: activeText)
    }

    func presentGrammarFixture(sourceAppName: String = "Lingobar") {
        invalidateAIRequest()
        beginLearningEncounter(false)
        actions = AppSettings.actionDescriptors
        currentHistoryRecord = nil
        activeResultSnapshots = [:]
        resetCollectionFeedback()
        resultIssue = nil
        resetSharedLearningInsights()
        resetFollowUpSession(sendsLayoutChange: false)
        let grammar = GrammarResult.fixture(id: AppSettings.grammarFixtureID) ?? .mockupFixture
        mode = .selection
        selectionSource = sourceAppName
        selectedText = grammar.sourceSentence
        action = LingobarActionDescriptor(builtInAction: .grammar)
        grammarResult = grammar
        result = grammar.lingobarResult(shortcut: shortcut(for: action))
        setSharedLearningInsights(from: grammar)
        activeResultSnapshots[action.id] = LingobarStoredResultSnapshot(result: result, grammarResult: grammar)
        showsResult = true
        isLoading = false
        loadingStartedAt = nil
        status = "语法 fixture"
        onLayoutChanged?()
    }

    func presentSetupGate(_ setupGateStatus: SetupGateStatus) {
        invalidateAIRequest()
        beginLearningEncounter(false)
        actions = AppSettings.actionDescriptors
        currentHistoryRecord = nil
        activeResultSnapshots = [:]
        resetCollectionFeedback()
        resetSharedLearningInsights()
        resetFollowUpSession(sendsLayoutChange: false)
        mode = .setup
        self.setupGateStatus = setupGateStatus
        showsResult = false
        isLoading = false
        loadingStartedAt = nil
        status = "需要完成设置"
        onLayoutChanged?()
    }

    func perform(_ newAction: LanguageAction) {
        guard let descriptor = actionDescriptor(for: newAction.actionID) else {
            return
        }
        perform(descriptor)
    }

    func perform(_ newAction: LingobarActionDescriptor) {
        guard !isLoading || newAction != action else { return }
        if newAction.builtInAction == .copy {
            copyResult()
            return
        }
        guard !activeText.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty else {
            status = "请输入内容"
            return
        }
        guard !newAction.isCustomPrompt || actions.contains(where: { $0.id == newAction.id }) else {
            status = "自定义动作已删除，无法重新生成"
            return
        }
        guard newAction.isAvailable(for: activeText) else {
            status = "\(newAction.title)仅支持英文内容"
            return
        }

        if newAction.builtInAction == .collect {
            recentCollectedPhraseID = nil
            saveCurrentHistorySnapshot()
            return
        }

        resetCollectionFeedback()
        if !isResultStale, let storedSnapshot = activeResultSnapshots[newAction.id] {
            applyStoredSnapshot(storedSnapshot, action: newAction, status: "已打开原结果")
            return
        }

        action = newAction
        grammarResult = nil
        currentHistoryRecord = nil
        resultIssue = nil

        result = pendingResult(for: newAction)
        showsResult = true
        onLayoutChanged?()
        runAIIfAvailable(for: newAction, text: activeText)
    }

    func submitInput() {
        guard !isLoading else { return }
        mode = .input
        beginLearningEncounter(false)
        let submittedText = inputText.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !submittedText.isEmpty else {
            status = "请输入内容"
            return
        }
        inputText = submittedText
        invalidateAIRequest()
        activeResultSnapshots = [:]
        currentHistoryRecord = nil
        grammarResult = nil
        resetCollectionFeedback()
        resetSharedLearningInsights()
        clearFollowUpKeepingDraft()
        guard action.isAvailable(for: inputText) else {
            showUnavailableAction(action)
            return
        }
        perform(action)
    }

    func selectInputAction(_ descriptor: LingobarActionDescriptor) {
        guard mode == .input,
              descriptor.isResultProducing else {
            return
        }
        invalidateAIRequest()
        resetCollectionFeedback()
        action = descriptor
        resultIssue = nil
        result = pendingResult(for: descriptor)
        showsResult = false
        grammarResult = nil
        currentHistoryRecord = nil
        activeResultSnapshots = [:]
        status = "已选择\(descriptor.title)"
    }

    func updateSelectedText(_ text: String) {
        guard selectedText != text else { return }
        selectedText = text
        if mode == .selection { invalidateEditedResult() }
    }

    private func invalidateEditedResult() {
        guard resultIssue != .edited || (mode == .input && inputText.isEmpty) else { return }
        cancelPendingRequests()
        invalidateAIRequest()
        beginLearningEncounter(false)
        resetCollectionFeedback()
        currentHistoryRecord = nil
        activeResultSnapshots = [:]
        grammarResult = nil
        resetSharedLearningInsights()
        clearFollowUpKeepingDraft()
        if mode == .input && inputText.isEmpty {
            showsResult = false
            closeFollowUp(sendsLayoutChange: false)
        }
        if showsResult {
            resultIssue = .edited
            status = "原文已修改"
        }
        onLayoutChanged?()
    }

    /// A provider or credential change must never continue an old request or
    /// forward an earlier provider's answers as chat context.
    func aiServiceDidChange() {
        beginLearningEncounter(false)
        cancelPendingRequests()
        invalidateAIRequest()
        grammarResultCache.removeAll()
        grammarCacheKeys.removeAll()
        clearFollowUpKeepingDraft()
        resetCollectionFeedback()
        resetSharedLearningInsights()
        grammarResult = nil
        currentHistoryRecord = nil
        activeResultSnapshots = [:]
        learningRepeatHint = nil
        if showsResult && (mode == .selection || mode == .input) {
            resultIssue = .serviceChanged
            result = pendingResult(for: action)
            status = "AI 服务已更改"
        }
        onLayoutChanged?()
    }

    private func clearFollowUpKeepingDraft() {
        let draft = followUpDraft
        resetFollowUpThread()
        followUpDraft = draft
    }

    func regenerateCurrentAction() {
        guard !isLoading else { return }
        if mode == .input {
            submitInput()
        } else {
            perform(action)
        }
    }

    var presentation: ResultPresentation {
        ResultPresentation(result: result, action: action.builtInAction, singleWord: isSingleWordTranslation)
    }

    var primaryResultText: String { presentation.primaryText }

    var orderedRewriteVariants: [LingobarRow] {
        let variants = presentation.rows
        guard let familiarRewrite, variants.contains(familiarRewrite.row) else { return variants }
        return [familiarRewrite.row] + variants.filter { $0 != familiarRewrite.row }
    }

    private func refreshFamiliarRewrite() {
        clearFamiliarRewrite()
        guard canUseResult, action.builtInAction == .rewrite else { return }
        let alternatives = presentation.rows
        guard !alternatives.isEmpty else { return }
        // A phrase may have been added in the Hub since the panel opened.
        // Read locally only after the rewrite has completed.
        rewriteMatchTask = Task.detached(priority: .userInitiated) { [weak self, store] in
            guard !Task.isCancelled, let saved = try? store.load(),
                  let match = FamiliarRewrite.match(alternatives: alternatives, saved: saved) else { return }
            await self?.applyFamiliarRewrite(match)
        }
    }

    private func applyFamiliarRewrite(_ match: FamiliarRewrite) {
        guard !Task.isCancelled, canUseResult, action.builtInAction == .rewrite else { return }
        familiarRewrite = match
    }

    private func clearFamiliarRewrite() {
        rewriteMatchTask?.cancel()
        rewriteMatchTask = nil
        if familiarRewrite != nil { familiarRewrite = nil }
    }

    var readingExpressions: [ReadingExpression] {
        guard canUseResult, !isSingleWordTranslation,
              action.builtInAction == .translate || action.builtInAction == .nuance else { return [] }
        return ReadingExpression.extract(from: result, source: activeText)
    }

    @Published private(set) var speakingExpression: String?

    func speakExpression(_ expression: ReadingExpression, speed: PronunciationSpeed) {
        guard readingExpressions.contains(expression) else { return }
        if speakingExpression != expression.id { stopPronunciation() }
        speakingExpression = expression.id
        pronunciation.toggle(speed, text: expression.wording, owner: playbackID)
    }

    func collectReadingExpression(_ expression: ReadingExpression) {
        guard readingExpressions.contains(expression) else { return }
        if result.defaultCollectionItem == expression.item && AppSettings.collectionTarget == .followCurrentPanel {
            _ = saveCurrentPhrase()
        } else {
            _ = collectFragment(expression.fragment)
        }
    }

    func savedReadingID(_ expression: ReadingExpression) -> UUID? {
        savedPhrases.first {
            $0.title == expression.title && $0.note == expression.meaning && $0.type == expression.type &&
            $0.sourceText == activeText && $0.sourceAppName == activeSourceAppName
        }?.id
    }

    var translationFocus: DefaultCollectionItem? {
        guard !isSingleWordTranslation,
              let item = result.defaultCollectionItem,
              CorpusExpression.key(for: activeText) != CorpusExpression.key(for: item.title),
              !HighlightedExpression(activeText, expression: item.title).matches.isEmpty else { return nil }
        return item
    }

    var pronunciationText: String { activeText.trimmingCharacters(in: .whitespacesAndNewlines) }

    var canPronounce: Bool {
        canUseResult && action.builtInAction == .pronounce && PronunciationPlayer.canRead(pronunciationText)
    }

    var playingPronunciation: PronunciationSpeed? { pronunciation.speed(for: playbackID) }
    var pronunciationError: String? { pronunciation.error(for: playbackID) }

    func togglePronunciation(_ speed: PronunciationSpeed) {
        guard canPronounce else { return }
        pronunciation.toggle(speed, text: pronunciationText, owner: playbackID)
    }

    func stopPronunciation() {
        pronunciation.stop(owner: playbackID)
        speakingExpression = nil
    }

    var canUseResult: Bool {
        (mode == .selection || mode == .input) && showsResult && !isLoading && resultIssue == nil &&
            activeResultSnapshots[action.id] != nil && !activeText.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty
    }

    func isAvailable(_ languageAction: LingobarActionDescriptor) -> Bool {
        if languageAction.builtInAction == .collect || languageAction.builtInAction == .copy {
            return canUseResult
        }
        return !activeText.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty && languageAction.isAvailable(for: activeText)
    }

    func isActionHighlighted(_ languageAction: LingobarActionDescriptor) -> Bool {
        if languageAction.builtInAction == .collect {
            return currentHistoryRecord?.isSaved == true
        }
        return action.id == languageAction.id
    }

    func togglePinned() {
        isPinned.toggle()
        status = isPinned ? "已固定" : "已取消固定"
    }

    var canUseFollowUp: Bool { canUseResult }

    var visibleLearningInsights: LingobarLearningInsights {
        sharedLearningInsights
    }

    var hasFollowUpExchange: Bool {
        !followUpThread.isEmpty
    }

    var followUpContextKind: String {
        if isFollowUpContextAnchored {
            isSingleWordTranslation ? "查词结果" : "\(action.title)结果"
        } else {
            "自由提问"
        }
    }

    var followUpContextText: String {
        if isFollowUpContextAnchored {
            let text = activeText.trimmingCharacters(in: .whitespacesAndNewlines)
            return text.isEmpty ? result.title : text
        }
        return "独立会话"
    }

    var followUpSendScope: String {
        guard canUseResult else { return "当前结果未就绪，问题暂时不会发送" }
        if isFollowUpContextAnchored {
            return "发送问题、当前原文和结果，以及本会话最近的问答"
        }
        return followUpThread.contains(where: \.isSuccessful)
            ? "发送问题和本次自由会话最近的问答"
            : "仅发送你输入的问题"
    }

    var followUpSuggestions: [String] {
        guard canUseResult, isFollowUpContextAnchored else { return [] }
        return switch action.builtInAction {
        case .grammar:
            [
                "这句最容易读错的是哪一层？",
                "这里为什么这样拆？",
                "帮我把这句改得更口语"
            ]
        case .rewrite:
            [
                "这个版本还能更自然吗？",
                "帮我改得更正式一点",
                "解释一下为什么这样改"
            ]
        case .nuance:
            [
                "哪些词透露了说话人的态度？",
                "换成更直接和更委婉的说法，各有什么不同？",
                "换个工作场景让我试着说一句，先别给答案"
            ]
        case .translate where isSingleWordTranslation:
            [
                "这个词最常用的意思是什么？",
                "用这个词造一个简单的句子",
                "它常和哪些词一起用？"
            ]
        case .translate:
            [
                "哪些词要连起来读？",
                "这句话里最容易误解的地方是什么？",
                "换个场景，给我一道同句型练习"
            ]
        case .examples:
            [
                "哪一句最适合邮件里用？",
                "帮我换一个更口语的场景",
                "解释一下这些例句的语气差别"
            ]
        case .pronounce:
            [
                "这里最该注意哪个重音？",
                "帮我拆一下连读",
                "这个词常见读错点是什么？"
            ]
        case .copy, .collect:
            [
                "这段话还能怎么表达？",
                "帮我解释关键表达",
                "给我一个可复用例句"
            ]
        case nil:
            [
                "这个结果还能换一种说法吗？",
                "帮我解释一下关键表达",
                "给我一个可复用版本"
            ]
        }
    }

    func toggleFollowUpPane() {
        guard canUseFollowUp || isFollowUpOpen else {
            status = "暂无可追问内容"
            return
        }
        if isFollowUpOpen {
            closeFollowUp()
        } else {
            isFollowUpOpen = true
            status = "追问已打开"
            onLayoutChanged?()
        }
    }

    func closeFollowUp(sendsLayoutChange: Bool = true) {
        let wasOpen = isFollowUpOpen
        isFollowUpOpen = false
        if wasOpen, sendsLayoutChange {
            onLayoutChanged?()
        }
    }

    func toggleFollowUpContextAnchor() {
        guard canUseResult else { return }
        resetFollowUpThread()
        isFollowUpContextAnchored.toggle()
        status = isFollowUpContextAnchored ? "已锚定上下文" : "已开启自由会话"
    }

    func submitFollowUp(_ overrideQuestion: String? = nil) {
        let question = (overrideQuestion ?? followUpDraft).trimmingCharacters(in: .whitespacesAndNewlines)
        guard !question.isEmpty else {
            status = "请输入追问"
            return
        }
        guard !isFollowUpLoading else {
            status = "追问生成中"
            return
        }
        guard canUseFollowUp else {
            status = "暂无可追问内容"
            return
        }
        guard let aiClient = makeAIClient() else {
            if followUpThread.last?.question != question || followUpThread.last?.isSuccessful == true {
                appendFollowUpExchange(
                    LingobarFollowUpExchange(question: question, answer: "请先完成 AI 设置后再追问。")
                )
            }
            followUpDraft = question
            status = "需要 AI 设置"
            return
        }

        let context = followUpContextSnapshot()
        let exchangeID: UUID
        if let failed = followUpThread.last,
           !failed.isSuccessful, !failed.isLoading, failed.question == question {
            exchangeID = failed.id
            updateFollowUpExchange(id: exchangeID) { exchange in
                exchange.answer = ""
                exchange.isLoading = true
            }
        } else {
            exchangeID = appendFollowUpExchange(
                LingobarFollowUpExchange(question: question, isLoading: true)
            )
        }
        followUpDraft = ""
        isFollowUpLoading = true
        status = "追问生成中"
        let requestID = UUID()
        activeFollowUpRequestID = requestID
        activeFollowUpExchangeID = exchangeID

        followUpRequestTask = Task { [weak self] in
            do {
                let completion = try await LingobarFollowUpCompletionDecoder.decode(
                    aiClient: aiClient,
                    context: context,
                    question: question
                )
                self?.completeFollowUp(completion, requestID: requestID)
            } catch {
                self?.failFollowUp(error, requestID: requestID)
            }
        }
    }

    func copyFollowUpAnswer(exchangeID: UUID? = nil) {
        guard canUseResult, let exchange = followUpExchange(for: exchangeID), exchange.isSuccessful else {
            return
        }
        recentCollectedPhraseID = nil
        pasteboard.clearContents()
        pasteboard.setString(exchange.answer, forType: .string)
        status = "已复制追问回答"
    }

    @discardableResult
    func collectFollowUpAnswer(exchangeID: UUID? = nil) -> UUID? {
        guard canUseResult, let exchange = followUpExchange(for: exchangeID), exchange.isSuccessful else {
            return nil
        }
        let answer = exchange.answer
        let key = exchange.key
        return collectFragment(
            LingobarCollectionFragment(
                title: key?.term ?? String(answer.prefix(42)),
                note: "追问回答",
                type: key == nil ? "文本" : "短语",
                rows: [
                    LingobarRow("问题", exchange.question),
                    LingobarRow("回答", answer)
                ]
            )
        )
    }

    @discardableResult
    func saveCurrentPhrase() -> UUID? {
        guard canUseResult else { return nil }
        let collectionTitle: String
        let note: String
        let type: String
        if AppSettings.collectionTarget == .originalSelection {
            collectionTitle = activeText
            note = "来自原文"
            type = "文本"
        } else {
            collectionTitle = result.defaultCollectionItem?.title ?? (result.defaultCollectionTitle.isEmpty ? activeText : result.defaultCollectionTitle)
            note = result.defaultCollectionItem?.note ?? result.summary
            type = result.defaultCollectionItem?.type ?? "文本"
        }
        return collectFragment(
            LingobarCollectionFragment(
                title: collectionTitle,
                note: note,
                type: type,
                rows: result.rows
            )
        )
    }

    @discardableResult
    func collectFragment(_ fragment: LingobarCollectionFragment) -> UUID? {
        guard canUseResult, !fragment.title.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty else {
            return nil
        }
        resetCollectionFeedback()
        let title = ["短语", "句型"].contains(fragment.type)
            ? String(fragment.title.trimmingCharacters(in: .whitespacesAndNewlines).prefix(160))
            : phraseTitle(from: fragment.title)
        guard !title.isEmpty else {
            return nil
        }
        let summary = fragment.note.isEmpty ? fragment.title : fragment.note
        let snapshotRows = fragment.rows.isEmpty
            ? [LingobarRow(fragment.type, fragment.title)]
            : fragment.rows
        let snapshot = LingobarResult(
            title: action.title,
            shortcut: shortcut(for: action),
            summary: summary,
            rows: snapshotRows,
            sideTitle: "后续动作",
            chips: [],
            moreActionTitle: action.moreActionTitle,
            defaultCollectionItem: DefaultCollectionItem(
                title: fragment.title,
                note: fragment.note,
                type: fragment.type
            )
        )
        var phrase = SavedPhrase(
            title: title,
            note: fragment.note,
            type: fragment.type.isEmpty ? "文本" : fragment.type,
            sourceText: activeText,
            sourceAppName: activeSourceAppName,
            sourceAction: action.builtInAction,
            sourceActionID: action.id,
            sourceActionTitle: action.title,
            resultSnapshot: snapshot
        )
        do {
            var phrases = try store.load()
            if let existing = phrases.first(where: {
                $0.title == phrase.title && $0.note == phrase.note && $0.type == phrase.type &&
                    $0.sourceText == phrase.sourceText && $0.sourceAppName == phrase.sourceAppName &&
                    $0.sourceActionID == phrase.sourceActionID && $0.resultSnapshot?.rows == snapshot.rows
            }) {
                phrase = existing
            } else {
                phrases.insert(phrase, at: 0)
                try store.save(phrases)
            }
            savedPhrases = phrases
        } catch {
            status = "收藏失败"
            saveFailureMessage = "收藏失败，可再次点按收藏重试"
            return nil
        }
        recentCollectedPhraseID = phrase.id
        status = "已收藏"
        return phrase.id
    }

    func saveCurrentHistorySnapshot() {
        guard canUseResult else { return }
        resetCollectionFeedback()
        guard let record = currentHistoryRecord ?? LingobarHistoryRecord.make(
            action: action,
            sourceText: activeText,
            sourceAppName: activeSourceAppName,
            result: result
        ) else {
            status = "暂无可保存内容"
            return
        }
        var savedRecord = record
        if currentHistoryRecord == nil, learningLookupStore != nil {
            savedRecord.usesLearningLookupLedger = true
        }
        savedRecord.isSaved = true
        let allowed = activeResultSnapshots.filter { $0.key == action.id || !privateActionIDs.contains($0.key) }
        savedRecord.resultSnapshots.merge(allowed) { _, new in new }
        do {
            let savedRecords = try historyStore.saveOrAppend(savedRecord)
            currentHistoryRecord = savedRecords.first { record in
                record.id == savedRecord.id || record.sourceText == savedRecord.sourceText
            } ?? savedRecord
            status = "已保存"
        } catch {
            status = "保存失败"
            saveFailureMessage = "保存失败，可再次点按保存重试"
        }
    }

    private func resetCollectionFeedback() {
        recentCollectedPhraseID = nil
        saveFailureMessage = nil
    }

    func copyResult() {
        guard canUseResult, !primaryResultText.isEmpty else { return }
        recentCollectedPhraseID = nil
        pasteboard.clearContents()
        pasteboard.setString(primaryResultText, forType: .string)
        status = "已复制"
    }

    private func configuredDefaultSelectionAction(for selection: String) -> LingobarActionDescriptor {
        let builtInDefault = LanguageAction.defaultSelectionAction(for: selection)
        let configuredID = builtInDefault == .rewrite
            ? AppSettings.defaultChineseMixedActionID
            : AppSettings.defaultEnglishActionID
        let configured = actionDescriptor(for: configuredID)
        if let configured {
            return configured
        }
        return actionDescriptor(for: builtInDefault.actionID)
            ?? LingobarActionDescriptor(builtInAction: builtInDefault)
    }

    private func actionDescriptor(for actionID: String?) -> LingobarActionDescriptor? {
        guard let actionID,
              !actionID.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty else {
            return nil
        }
        if let descriptor = actions.first(where: { $0.id == actionID }) {
            return descriptor
        }
        return AppSettings.actionDescriptors.first { $0.id == actionID }
    }

    private func showUnavailableAction(_ unavailableAction: LingobarActionDescriptor) {
        invalidateAIRequest()
        action = unavailableAction
        resultIssue = .unavailable("修改原文或选择其他动作。语法解析仅支持英文。")
        grammarResult = nil
        result = errorResult(message: "\(unavailableAction.title)暂不支持当前文本。")
        showsResult = true
        isLoading = false
        loadingStartedAt = nil
        status = "\(unavailableAction.title)不适用"
        onLayoutChanged?()
    }

    private func recentSelectionHistoryRecord() -> LingobarHistoryRecord? {
        guard let records = try? historyStore.load() else {
            return nil
        }
        return records.first { record in
            !record.sourceText.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty &&
                record.sourceAppName != "输入模式"
        }
    }

    private func clipboardText() -> String {
        pasteboard.string(forType: .string)?
            .trimmingCharacters(in: .whitespacesAndNewlines) ?? ""
    }

    func reopenInlineSelection(_ text: String) {
        let selectedText = normalizedInlineSelection(text)
        guard !selectedText.isEmpty else {
            return
        }
        inputText = ""
        present(selection: selectedText, sourceAppName: "Lingobar", recordsLearningEncounter: false)
    }

    func presentSnapshot(
        sourceText: String,
        sourceAppName: String,
        sourceAction: LanguageAction?,
        sourceActionID: String? = nil,
        sourceActionTitle: String? = nil,
        resultSnapshot: LingobarResult,
        grammarSnapshot: GrammarResult? = nil,
        resultSnapshots: [String: LingobarStoredResultSnapshot] = [:]
    ) {
        actions = AppSettings.actionDescriptors
        invalidateAIRequest()
        beginLearningEncounter(false)
        resetSharedLearningInsights()
        resetFollowUpSession(sendsLayoutChange: false)
        mode = .selection
        selectionSource = sourceAppName.isEmpty ? "Lingobar" : sourceAppName
        selectedText = sourceText.trimmingCharacters(in: .whitespacesAndNewlines)
        inputText = ""
        action = snapshotActionDescriptor(
            sourceAction: sourceAction,
            sourceActionID: sourceActionID,
            sourceActionTitle: sourceActionTitle
        )
        var snapshots = resultSnapshots
        snapshots[action.id] = LingobarStoredResultSnapshot(
            result: resultSnapshot,
            grammarResult: grammarSnapshot ?? resultSnapshots[action.id]?.grammarResult
        )
        activeResultSnapshots = snapshots.filter { !$0.value.result.isLegacyError }
        privateActionIDs.removeAll()
        resetCollectionFeedback()
        resultIssue = resultSnapshot.isLegacyError
            ? .failure("这条历史只保存了出错提示。重新生成后即可使用。", needsSettings: false)
            : nil
        grammarResult = action.builtInAction == .grammar ? activeResultSnapshots[action.id]?.grammarResult : nil
        if let grammarSnapshot = grammarSnapshot ?? activeResultSnapshots[LanguageAction.grammar.actionID]?.grammarResult {
            setSharedLearningInsights(from: grammarSnapshot)
        }
        result = resultSnapshot
        showsResult = true
        isLoading = false
        loadingStartedAt = nil
        currentHistoryRecord = nil
        status = resultIssue == nil ? "已打开原结果" : "需要重新生成"
        refreshFamiliarRewrite()
        onLayoutChanged?()
    }

    private func snapshotActionDescriptor(
        sourceAction: LanguageAction?,
        sourceActionID: String?,
        sourceActionTitle: String?
    ) -> LingobarActionDescriptor {
        if let sourceActionID,
           let descriptor = actionDescriptor(for: sourceActionID) {
            return descriptor
        }
        if let sourceActionID,
           sourceActionID.hasPrefix("custom:"),
           let id = UUID(uuidString: String(sourceActionID.dropFirst("custom:".count))) {
            let title = sourceActionTitle?
                .trimmingCharacters(in: .whitespacesAndNewlines) ?? ""
            if !title.isEmpty {
                return LingobarActionDescriptor(
                    customPromptAction: CustomPromptAction(
                        id: id,
                        title: title,
                        promptTemplate: "",
                        createdAt: .distantPast
                    )
                )
            }
        }
        if let sourceAction,
           let descriptor = actionDescriptor(for: sourceAction.actionID) {
            return descriptor
        }
        return configuredDefaultSelectionAction(for: selectedText)
    }

    private func applyStoredSnapshot(
        _ snapshot: LingobarStoredResultSnapshot,
        action newAction: LingobarActionDescriptor,
        status message: String
    ) {
        invalidateAIRequest()
        action = newAction
        grammarResult = newAction.builtInAction == .grammar ? snapshot.grammarResult : nil
        result = snapshot.result
        resultIssue = nil
        showsResult = true
        isLoading = false
        loadingStartedAt = nil
        status = message
        refreshFamiliarRewrite()
        onLayoutChanged?()
    }

    func insertResult() {
        guard canUseResult, !primaryResultText.isEmpty else { return }
        pasteboard.clearContents()
        pasteboard.setString(primaryResultText, forType: .string)
        status = "Ready to paste"
    }

    private var activeText: String {
        mode == .input ? inputText : selectedText
    }

    var isSingleWordTranslation: Bool {
        action.builtInAction == .translate && Self.isSingleEnglishWord(activeText)
    }

    private var activeSourceAppName: String {
        mode == .input ? "输入模式" : selectionSource
    }

    private func resetFollowUpSession(sendsLayoutChange: Bool = true) {
        closeFollowUp(sendsLayoutChange: sendsLayoutChange)
        resetFollowUpThread()
        isFollowUpContextAnchored = true
    }

    private func resetFollowUpThread() {
        cancelFollowUpRequest()
        followUpDraft = ""
        followUpThread = []
    }

    private func cancelFollowUpRequest() {
        activeFollowUpRequestID = UUID()
        activeFollowUpExchangeID = nil
        followUpRequestTask?.cancel()
        followUpRequestTask = nil
        followUpRevealTask?.cancel()
        followUpRevealTask = nil
        isFollowUpLoading = false
    }

    private func followUpContextSnapshot() -> LingobarFollowUpContextSnapshot {
        let anchor = isFollowUpContextAnchored
            ? LingobarFollowUpAnchor(
                mode: mode,
                actionTitle: action.title,
                sourceText: activeText,
                resultTitle: result.title,
                resultSummary: result.summary,
                resultRows: result.rows
            )
            : nil
        return LingobarFollowUpContextSnapshot(
            anchor: anchor,
            conversation: followUpConversationContext()
        )
    }

    private func completeFollowUp(_ completion: LingobarFollowUpCompletion, requestID: UUID) {
        guard activeFollowUpRequestID == requestID,
              let exchangeID = activeFollowUpExchangeID else {
            return
        }
        followUpRequestTask = nil
        followUpRevealTask?.cancel()
        updateFollowUpExchange(id: exchangeID) { exchange in
            exchange.answer = ""
            exchange.key = nil
            exchange.isLoading = true
        }
        let answer = completion.answer.trimmingCharacters(in: .whitespacesAndNewlines)
        followUpRevealTask = Task { @MainActor in
            for chunk in Self.followUpRevealChunks(from: answer) {
                guard activeFollowUpRequestID == requestID, !Task.isCancelled else {
                    return
                }
                updateFollowUpExchange(id: exchangeID) { exchange in
                    exchange.answer += chunk
                }
                try? await Task.sleep(nanoseconds: 18_000_000)
            }
            guard activeFollowUpRequestID == requestID, !Task.isCancelled else {
                return
            }
            updateFollowUpExchange(id: exchangeID) { exchange in
                exchange.key = completion.key
                exchange.isLoading = false
                exchange.isSuccessful = true
            }
            isFollowUpLoading = false
            status = "追问完成"
            followUpRevealTask = nil
        }
    }

    private func failFollowUp(_ error: Error, requestID: UUID) {
        guard activeFollowUpRequestID == requestID,
              let exchangeID = activeFollowUpExchangeID else {
            return
        }
        followUpRequestTask = nil
        followUpRevealTask?.cancel()
        followUpRevealTask = nil
        updateFollowUpExchange(id: exchangeID) { exchange in
            exchange.answer = error is DecodingError
                ? "AI 返回的追问格式不符合预期，请重试。"
                : userFacingAIErrorMessage(error)
            exchange.key = nil
            exchange.isLoading = false
        }
        if followUpDraft.isEmpty, let failed = followUpExchange(for: exchangeID) {
            followUpDraft = failed.question
        }
        isFollowUpLoading = false
        status = "追问失败"
    }

    @discardableResult
    private func appendFollowUpExchange(_ exchange: LingobarFollowUpExchange) -> UUID {
        followUpThread.append(exchange)
        return exchange.id
    }

    private func updateFollowUpExchange(
        id: UUID,
        _ transform: (inout LingobarFollowUpExchange) -> Void
    ) {
        guard let index = followUpThread.firstIndex(where: { $0.id == id }) else {
            return
        }
        var exchange = followUpThread[index]
        transform(&exchange)
        followUpThread[index] = exchange
    }

    private func followUpExchange(for id: UUID?) -> LingobarFollowUpExchange? {
        if let id {
            return followUpThread.first { $0.id == id }
        }
        return followUpThread.last
    }

    private func followUpConversationContext() -> [LingobarFollowUpConversationTurn] {
        followUpThread
            .filter(\.isSuccessful)
            .suffix(6)
            .map {
                LingobarFollowUpConversationTurn(
                    question: $0.question,
                    answer: $0.answer
                )
            }
    }

    private static func followUpRevealChunks(from answer: String) -> [String] {
        var chunks: [String] = []
        var buffer = ""
        for character in answer {
            buffer.append(character)
            if buffer.count >= 2 || character.isWhitespace || "，。！？；：,.!?;:".contains(character) {
                chunks.append(buffer)
                buffer = ""
            }
        }
        if !buffer.isEmpty {
            chunks.append(buffer)
        }
        return chunks
    }

    private func invalidateAIRequest() {
        clearFamiliarRewrite()
        stopPronunciation()
        activeAIRequestID = UUID()
        completionTask?.cancel()
        completionTask = nil
        isLoading = false
        loadingStartedAt = nil
    }

    func cancelPendingRequests() {
        clearFamiliarRewrite()
        stopPronunciation()
        // Switching tabs can leave a reusable grammar task behind the visible result.
        // Explicit dismissal must also stop that task before it requests more sections.
        for task in grammarRequests.values { task.cancel() }
        grammarRequests.removeAll()
        if isLoading {
            invalidateAIRequest()
            resultIssue = .cancelled
            grammarResult = nil
            status = "已取消生成"
        }
        if isFollowUpLoading {
            if let exchangeID = activeFollowUpExchangeID,
               let index = followUpThread.firstIndex(where: { $0.id == exchangeID }) {
                let interrupted = followUpThread.remove(at: index)
                if followUpDraft.isEmpty { followUpDraft = interrupted.question }
            }
            cancelFollowUpRequest()
            status = "已取消追问"
        }
    }

    private func runAIIfAvailable(for action: LingobarActionDescriptor, text: String) {
        invalidateAIRequest()
        recordsCurrentRequest = AppSettings.recordsHistory
        if action.builtInAction != .translate && (AppDistribution.isStore || selectionSource == "手动输入") {
            beginLearningEncounter(false)
        }
        guard let aiClient = makeAIClient() else {
            status = "需要 AI 设置"
            grammarResult = nil
            loadingStartedAt = nil
            let message = "请先配置 AI 服务和模型，保存后再试。"
            resultIssue = .failure(message, needsSettings: true)
            result = errorResult(message: message)
            onLayoutChanged?()
            return
        }

        let historySourceText = text
        let historySourceAppName = mode == .input ? "输入模式" : selectionSource
        let requestID = activeAIRequestID
        if action.builtInAction != .grammar, mode == .selection,
           let key = grammarRequestKey(for: text, configuration: aiClient.configuration),
           let cachedGrammar = grammarResultCache[key] {
            setSharedLearningInsights(from: cachedGrammar)
        }

        let grammarKey = action.builtInAction == .grammar
            ? grammarRequestKey(for: text, configuration: aiClient.configuration)
            : nil
        if let grammarKey, let cachedGrammar = grammarResultCache[grammarKey] {
            completeAIRequest(
                .grammar(cachedGrammar),
                action: action,
                requestID: requestID,
                historySourceText: historySourceText,
                historySourceAppName: historySourceAppName,
                countsLearningEncounter: false
            )
            return
        }

        isLoading = true
        loadingStartedAt = Date()
        status = "AI 生成中"
        recordUITestMetric(event: "start", action: action.id, requestID: requestID)
        onLayoutChanged?()

        if let grammarKey {
            let existingTask = grammarRequests[grammarKey]
            let grammarTask = existingTask ?? Task.detached(priority: .userInitiated) { [weak self] in
                try await LingobarAICompletionDecoder.decodeGrammar(
                    aiClient: aiClient,
                    user: text,
                    onSpine: { [weak self] partial in
                        await self?.completeGrammarSpine(
                            partial,
                            action: action,
                            requestID: requestID
                        )
                    }
                )
            }
            grammarRequests[grammarKey] = grammarTask
            Task {
                do {
                    let grammar = try await grammarTask.value
                    if existingTask == nil && grammarRequests[grammarKey] == grammarTask && !grammarTask.isCancelled {
                        grammarRequests[grammarKey] = nil
                        rememberGrammarResult(grammar, for: grammarKey)
                    }
                    completeAIRequest(
                        .grammar(grammar),
                        action: action,
                        requestID: requestID,
                        historySourceText: historySourceText,
                        historySourceAppName: historySourceAppName
                    )
                } catch {
                    if existingTask == nil && grammarRequests[grammarKey] == grammarTask && !grammarTask.isCancelled {
                        grammarRequests[grammarKey] = nil
                    }
                    failGrammarRequest(error, requestID: requestID)
                }
            }
            return
        }

        let system = systemPrompt(for: action, text: text)
        let user = action.customPromptAction?.userPrompt(for: text) ?? text
        let completionTask = Task.detached(priority: .userInitiated) {
            if let builtInAction = action.builtInAction {
                return try await LingobarAICompletionDecoder.decode(
                    action: builtInAction,
                    aiClient: aiClient,
                    system: system,
                    user: user
                )
            }
            return try await LingobarAICompletionDecoder.decodeCustom(
                aiClient: aiClient,
                system: system,
                user: user
            )
        }
        self.completionTask = completionTask
        Task {
            do {
                let decoded = try await completionTask.value
                self.completeAIRequest(
                    decoded,
                    action: action,
                    requestID: requestID,
                    historySourceText: historySourceText,
                    historySourceAppName: historySourceAppName
                )
            } catch {
                self.failAIRequest(error, requestID: requestID)
            }
        }
    }

    private func completeGrammarSpine(
        _ grammar: GrammarResult,
        action: LingobarActionDescriptor,
        requestID: UUID
    ) {
        guard activeAIRequestID == requestID else {
            return
        }
        grammarResult = grammar
        result = grammar.lingobarResult(shortcut: shortcut(for: action))
        status = "正在提取主干"
        showsResult = true
        recordUITestMetric(event: "spine", action: action.id, requestID: requestID)
        onLayoutChanged?()
    }

    private func failGrammarRequest(_ error: Error, requestID: UUID) {
        guard activeAIRequestID == requestID else {
            return
        }

        if grammarResult != nil {
            resultIssue = failureIssue(for: error)
            status = "语法补全失败"
            isLoading = false
            recordUITestMetric(event: "partial_failure", action: .grammar, requestID: requestID, error: error)
            loadingStartedAt = nil
            onLayoutChanged?()
            return
        }

        failAIRequest(error, requestID: requestID)
    }

    private func completeAIRequest(
        _ decoded: LingobarAICompletionResult,
        action: LingobarActionDescriptor,
        requestID: UUID,
        historySourceText: String,
        historySourceAppName: String,
        countsLearningEncounter: Bool = true
    ) {
        guard activeAIRequestID == requestID else {
            return
        }
        completionTask = nil

        var completedGrammarResult: GrammarResult?
        switch decoded {
        case .grammar(let decodedGrammar):
            let grammar = decodedGrammar
            grammarResult = grammar
            completedGrammarResult = grammar
            result = grammar.lingobarResult(shortcut: shortcut(for: action))
            setSharedLearningInsights(from: grammar)
        case .structured(let structured):
            grammarResult = nil
            result = structured.lingobarResult(shortcut: shortcut(for: action))
            if action.builtInAction == .nuance || (action.builtInAction == .translate && !isSingleWordTranslation) {
                result = result.checkingExpressions(in: historySourceText)
            }
        }

        resultIssue = nil
        status = "AI 完成"
        isLoading = false
        recordUITestMetric(event: "complete", action: action.id, requestID: requestID)
        loadingStartedAt = nil
        onLayoutChanged?()
        recordCompletedHistory(
            action: action,
            sourceText: historySourceText,
            sourceAppName: historySourceAppName,
            result: result,
            grammarSnapshot: completedGrammarResult,
            countsLearningEncounter: countsLearningEncounter
        )
        refreshFamiliarRewrite()
    }

    private func failAIRequest(_ error: Error, requestID: UUID) {
        guard activeAIRequestID == requestID else {
            return
        }
        completionTask = nil

        grammarResult = nil
        let issue = failureIssue(for: error)
        resultIssue = issue
        result = errorResult(message: issue.message)
        if error is DecodingError {
            status = "格式错误"
        } else {
            status = issue == .cancelled ? "已取消生成" : "AI 不可用"
        }
        isLoading = false
        recordUITestMetric(event: "failure", action: action.id, requestID: requestID, error: error)
        loadingStartedAt = nil
        onLayoutChanged?()
    }

    private func recordUITestMetric(
        event: String,
        action: LanguageAction,
        requestID: UUID,
        error: Error? = nil
    ) {
        recordUITestMetric(event: event, action: action.rawValue, requestID: requestID, error: error)
    }

    private func recordUITestMetric(
        event: String,
        action: String,
        requestID: UUID,
        error: Error? = nil
    ) {
        let path = AppSettings.uiTestMetricsPath
        guard !path.isEmpty else {
            return
        }

        let elapsed = loadingStartedAt.map { Date().timeIntervalSince($0) }
        let payload = UITestMetricEvent(
            event: event,
            action: action,
            requestID: requestID.uuidString,
            elapsed: elapsed,
            status: status,
            error: error.map { error in
                if case let OpenAICompatibleError.server(status, _) = error { return "HTTP \(status)" }
                if let urlError = error as? URLError { return "URL \(urlError.code.rawValue)" }
                return error is DecodingError ? "decoding" : "request"
            }
        )
        guard let data = try? JSONEncoder().encode(payload),
              var line = String(data: data, encoding: .utf8) else {
            return
        }
        line.append("\n")

        let url = URL(fileURLWithPath: path)
        do {
            try FileManager.default.createDirectory(at: url.deletingLastPathComponent(), withIntermediateDirectories: true)
            if !FileManager.default.fileExists(atPath: path) {
                FileManager.default.createFile(atPath: path, contents: nil)
            }
            let handle = try FileHandle(forWritingTo: url)
            try handle.seekToEnd()
            try handle.write(contentsOf: Data(line.utf8))
            try handle.close()
        } catch {
            // UI metrics are best-effort and must never affect Lingobar behavior.
        }
    }

    private func grammarRequestKey(
        for text: String,
        configuration: AIProviderConfiguration
    ) -> GrammarRequestKey? {
        let sourceText = text.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !sourceText.isEmpty,
              let baseURL = configuration.normalizedBaseURL else {
            return nil
        }
        return GrammarRequestKey(
            sourceText: sourceText,
            baseURLString: baseURL.absoluteString,
            model: configuration.normalizedModel
        )
    }

    private func rememberGrammarResult(_ grammar: GrammarResult, for key: GrammarRequestKey) {
        grammarResultCache[key] = grammar
        grammarCacheKeys.removeAll { $0 == key }
        grammarCacheKeys.append(key)

        while grammarCacheKeys.count > grammarCacheLimit {
            let oldestKey = grammarCacheKeys.removeFirst()
            grammarResultCache.removeValue(forKey: oldestKey)
        }
    }

    private func setSharedLearningInsights(from grammar: GrammarResult) {
        let insights = grammar.learningInsights
        if sharedLearningInsights != insights {
            sharedLearningInsights = insights
        }
        updateCurrentGrammarResultLearningInsights(insights)
    }

    private func updateCurrentGrammarResultLearningInsights(_ insights: LingobarLearningInsights) {
        guard action.builtInAction == .grammar,
              let grammarResult,
              grammarResult.learningInsights != insights else {
            return
        }
        let updatedGrammar = grammarResult.applyingLearningInsights(insights)
        self.grammarResult = updatedGrammar
        result = updatedGrammar.lingobarResult(shortcut: shortcut(for: action))
    }

    private func resetSharedLearningInsights() {
        sharedLearningInsights = .empty
    }

    private func recordCompletedHistory(
        action: LingobarActionDescriptor,
        sourceText: String,
        sourceAppName: String,
        result: LingobarResult,
        grammarSnapshot: GrammarResult? = nil,
        countsLearningEncounter: Bool
    ) {
        activeResultSnapshots[action.id] = LingobarStoredResultSnapshot(
            result: result,
            grammarResult: grammarSnapshot
        )
        guard recordsCurrentRequest && AppSettings.recordsHistory else {
            privateActionIDs.insert(action.id)
            pendingLearningEncounter = nil
            currentHistoryRecord = nil
            return
        }
        privateActionIDs.remove(action.id)
        guard var record = LingobarHistoryRecord.make(
            action: action,
            sourceText: sourceText,
            sourceAppName: sourceAppName,
            result: result,
            grammarSnapshot: grammarSnapshot
        ) else {
            return
        }
        if learningLookupStore != nil {
            record.usesLearningLookupLedger = true
        }
        record.resultSnapshots.merge(activeResultSnapshots.filter { !privateActionIDs.contains($0.key) }) { _, new in new }
        if let records = try? historyStore.append(record),
           let mergedRecord = records.first(where: { $0.sourceText == record.sourceText || $0.id == record.id }) {
            currentHistoryRecord = mergedRecord
            if countsLearningEncounter {
                recordLearningEncounter(record, historyID: mergedRecord.id, history: records)
            }
        } else {
            currentHistoryRecord = record
        }
    }

    private func beginLearningEncounter(_ enabled: Bool) {
        pendingLearningEncounter = enabled && learningLookupStore != nil ? UUID() : nil
        learningRepeatHint = nil
    }

    private func recordLearningEncounter(
        _ record: LingobarHistoryRecord,
        historyID: UUID,
        history: [LingobarHistoryRecord]
    ) {
        guard mode == .selection, let id = pendingLearningEncounter, let learningLookupStore else { return }
        let lookup = CorpusLookup(id: id, historyID: historyID, record: record)
        do {
            let lookups = try learningLookupStore.append(lookup, retaining: Set(history.map(\.id)))
            pendingLearningEncounter = nil
            let index = CorpusIndex(history: history, collection: [], lookups: lookups)
            let candidates = Set(lookup.expressionIDs)
            learningRepeatHint = index.entries
                .filter { candidates.contains($0.id) }
                .compactMap { index.repeatHint(for: $0.expression, excluding: id) }
                .max { $0.lastEncounteredAt < $1.lastEncounteredAt }
        } catch {
            status = "AI 完成 · 遇见记录未保存"
        }
    }

    /// Invalidate copies held by the floating panel when library content is removed.
    @discardableResult
    func discardLearningContent(matching sourceText: String?) -> Bool {
        let key = sourceText.map(CorpusExpression.key)
        let limit = LingobarHistoryLimits.sourceTextLength
        let mayBeTruncated = sourceText?.count == limit
        func matches(_ text: String) -> Bool {
            guard let key else { return true }
            if CorpusExpression.key(for: text) == key { return true }
            // History trims before capping, while panels and grammar caches hold the full source.
            guard mayBeTruncated else { return false }
            let prefix = text.trimmingCharacters(in: .whitespacesAndNewlines).prefix(limit)
            return CorpusExpression.key(for: String(prefix)) == key
        }

        for requestKey in Array(grammarRequests.keys) where matches(requestKey.sourceText) {
            grammarRequests.removeValue(forKey: requestKey)?.cancel()
        }
        grammarCacheKeys.removeAll { cacheKey in
            guard matches(cacheKey.sourceText) else { return false }
            grammarResultCache.removeValue(forKey: cacheKey)
            return true
        }
        savedPhrases = (try? store.load()) ?? []
        guard matches(activeText) else {
            refreshFamiliarRewrite()
            if let id = recentCollectedPhraseID, !savedPhrases.contains(where: { $0.id == id }) {
                resetCollectionFeedback()
            }
            return false
        }
        present(selection: nil, recordsLearningEncounter: false, prefillsClipboard: false)
        selectedText = ""
        return true
    }

    private static func isSingleEnglishWord(_ text: String) -> Bool {
        text.trimmingCharacters(in: .whitespacesAndNewlines)
            .range(of: #"^[A-Za-z]+(?:['’-][A-Za-z]+)*$"#, options: .regularExpression) != nil
    }

    private func systemPrompt(for action: LingobarActionDescriptor, text: String) -> String {
        let schema = """
        Return ONLY JSON with this schema:
        {"title":"\(action.title)","summary":"...","rows":[{"label":"...","value":"..."}],"chips":["..."],"moreActionTitle":"\(action.moreActionTitle)","defaultCollectionItem":{"title":"...","note":"...","type":"短语|常用语|英文|例句|句型|文本"}}
        Do not include learningInsights here. 固定搭配, 常见词组, and 语法点 are shared from the cached grammar result so every action tab shows the same learning sections.
        """
        if let customPromptAction = action.customPromptAction {
            return """
            You are Lingobar, a concise bilingual English learning assistant. The UI language is Simplified Chinese.
            Follow the user's saved instruction exactly while preserving the source text's meaning unless the instruction explicitly asks otherwise.
            Saved action title: \(customPromptAction.title)
            \(schema)
            """
        }

        let readingPrompt = """
        The learner knows most words. Focus on idioms, collocations, phrasal verbs and reusable sentence frames, never list ordinary words.
        Add a separate top-level "phrases" array with zero to two objects {"en":"base form","zh":"short Chinese meaning in this context"}.
        Use only expressions supported by the exact source text. For a phrasal verb use its base form (e.g. "put off" for "put it off", "end up" for "ended up"). Keep necessary prepositions. For sentence frames use … between two exact anchors.
        If unsure use the exact wording. Do not make up expressions to fill a quota. If no useful expression exists return [].
        Set defaultCollectionItem to the first phrase with its Chinese meaning. Use 短语 for collocations, 常用语 for idiomatic conversational formulas, 句型 for reusable frames, or the original text and 文本 if there is no phrase.
        """
        return switch action.builtInAction {
        case .nuance:
            """
            You are Lingobar's English usage coach. Explain the speaker's intent in natural Simplified Chinese in summary, in one short sentence.
            Prefer the interpretation supported by the source. If tone depends on context, state the uncertainty. Never infer sarcasm, politeness or refusal without evidence.
            In rows, use unique labels: 「语气」 for the tone or use in this context, 「容易误读」 only for a real pitfall, 「换个说法」 for one natural English alternative and a short Chinese contrast, 「换个场景」 for a new short English example with a Chinese gloss. Omit unsupported rows. For a neutral sentence explain usage without inventing subtext.
            If the source is Chinese, suggest an idiomatic English version and explain its register. Do not extract English phrases absent from the source.
            \(schema)
            \(readingPrompt)
            """
        case .translate where Self.isSingleEnglishWord(text):
            """
            You are Lingobar, an English–Chinese dictionary. Explain the single English word in Simplified Chinese.
            Put its main meanings in summary. Return two rows in order: 释义 (common meanings) and 词性 (parts of speech in Chinese).
            Use natural explanations and distinguish meanings when the word has multiple common uses.
            Set defaultCollectionItem title to the English word, note to its main Chinese meanings and part of speech, and type to 英文.
            \(schema)
            """
        case .translate:
            """
            You are Lingobar, a concise English learning assistant. Translate the user's text into Chinese.
            The summary must translate the entire sentence, including negation, conditions, quantities and pronouns. Never replace it with a phrase gloss.
            For rows, return these labels exactly and in order:
            1. 通用: natural everyday translation.
            2. 书面: polished written translation.
            3. 意译: freer translation that preserves meaning and tone.
            Optionally add one short 语感 row only if a wording nuance matters.
            Do not invent fixed phrase explanations when the source text does not contain that phrase.
            \(schema)
            \(readingPrompt)
            """
        case .rewrite:
            """
            You are Lingobar, a precise English rewriting assistant.
            Rewrite the user's text into natural English. Preserve the user's meaning; do not answer the user's question, evaluate their idea, add new advice, or translate into Chinese.
            Output language rules:
            - summary, every rows[].value, and defaultCollectionItem.title MUST be English-only.
            - Do not include Chinese characters in summary, rows[].value, or defaultCollectionItem.title.
            - UI labels may be Chinese.
            For rows, return these labels exactly and in order:
            1. 主要版本: the best natural English rewrite.
            2. 随意: a casual version.
            3. 正式: a formal version.
            4. 简洁: a concise version.
            5. 地道: an idiomatic version.
            \(schema)
            """
        case .grammar:
            "Grammar uses staged prompts in LingobarAICompletionDecoder."
        case .examples:
            """
            You are Lingobar. Produce 3 to 5 distinct, everyday English examples.
            Put the first, shortest example in summary and only the remaining examples in rows.
            Use a short Simplified Chinese situation label for each row. Keep values in simple English.
            \(schema)
            """
        case .pronounce:
            "You are Lingobar. Provide pronunciation guidance: stress, linking, and common mistakes. \(schema)"
        case .copy, .collect, nil:
            "You are Lingobar, a concise bilingual English learning assistant. \(schema)"
        }
    }

    private func errorResult(message: String) -> LingobarResult {
        LingobarResult(
            title: "出错", shortcut: shortcut(for: action), summary: message,
            rows: [], sideTitle: "", chips: []
        )
    }

    private func failureIssue(for error: Error) -> ResultIssue {
        if error is CancellationError || (error as? URLError)?.code == .cancelled { return .cancelled }
        if error is DecodingError {
            return .failure(decodingErrorMessage(for: action), needsSettings: false)
        }
        let needsSettings: Bool
        switch error {
        case OpenAICompatibleError.unusableConfiguration, OpenAICompatibleError.server(401, _),
             OpenAICompatibleError.server(403, _), OpenAICompatibleError.server(404, _):
            needsSettings = true
        default:
            needsSettings = false
        }
        return .failure(userFacingAIErrorMessage(error), needsSettings: needsSettings)
    }

    private func userFacingAIErrorMessage(_ error: Error) -> String {
        if let urlError = error as? URLError {
            switch urlError.code {
            case .notConnectedToInternet, .networkConnectionLost:
                return "网络已断开。重新连接后再试。"
            case .timedOut:
                return "AI 请求超时，请稍后重试。"
            case .cannotFindHost, .cannotConnectToHost:
                return "无法连接 AI 服务。请检查网络和服务地址。"
            default: break
            }
        }
        if let providerError = error as? OpenAICompatibleError {
            switch providerError {
            case .server(let statusCode, _):
                switch statusCode {
                case 401: return "AI 服务未通过身份验证（HTTP 401）。请检查密钥。"
                case 403: return "AI 服务拒绝了请求（HTTP 403）。请检查账号和模型权限。"
                case 404: return "找不到 AI 服务或模型（HTTP 404）。请检查服务地址和模型名称。"
                case 429: return "请求过于频繁或额度已用完（HTTP 429）。请稍后重试或检查额度。"
                case 500...599: return "AI 服务暂时不可用（HTTP \(statusCode)），请稍后重试。"
                default: return "AI 请求失败（HTTP \(statusCode)）。请检查服务配置。"
                }
            case .unusableConfiguration:
                return "请先配置 AI 服务和模型，保存后再试。"
            case .invalidResponse:
                return "AI 服务返回了无效响应，请重试。"
            case .emptyCompletion:
                return "AI 返回了空结果，请重试。"
            }
        }
        return "AI 请求失败，请重试或检查 AI 设置。"
    }

    private func decodingErrorMessage(for action: LingobarActionDescriptor) -> String {
        if action.builtInAction == .grammar {
            return "AI 返回结构不符合语法面板，请重试。"
        }
        return "AI 返回结构不符合\(action.title)结果，请重试。"
    }

    func shortcut(for action: LingobarActionDescriptor) -> String {
        LingobarActionCatalog.shortcut(for: action, in: actions)
    }

    private func pendingResult(for action: LingobarActionDescriptor) -> LingobarResult {
        Self.pendingResult(for: action, actionDescriptors: actions)
    }

    private static func pendingResult(
        for action: LingobarActionDescriptor,
        actionDescriptors: [LingobarActionDescriptor]
    ) -> LingobarResult {
        LingobarResult(
            title: action.title,
            shortcut: LingobarActionCatalog.shortcut(for: action, in: actionDescriptors),
            summary: "正在请求 AI…",
            rows: [],
            sideTitle: "后续动作",
            chips: [],
            moreActionTitle: action.moreActionTitle,
            defaultCollectionTitle: ""
        )
    }

    private func phraseTitle(from text: String) -> String {
        let trimmed = text.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmed.isEmpty else {
            return "Untitled phrase"
        }
        return String(trimmed.prefix(42))
    }

    private func normalizedInlineSelection(_ text: String) -> String {
        text.trimmingCharacters(in: .whitespacesAndNewlines)
    }
}

private struct UITestMetricEvent: Encodable {
    var event: String
    var action: String
    var requestID: String
    var elapsed: TimeInterval?
    var status: String
    var error: String?
    var recordedAt = Date()
}
