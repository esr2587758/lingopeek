import Combine
import Foundation
import LingobarCore

@MainActor
final class AIServiceEditor: ObservableObject {
    enum Feedback: Equatable {
        case idle
        case testing
        case success(String)
        case failure(String)
    }

    let store: AIServiceStore
    @Published private(set) var profile: AIServiceProfile
    @Published private(set) var tokenDraft = ""
    @Published var revealToken = false
    @Published var allowsSending = false
    @Published private(set) var feedback: Feedback = .idle
    private var testTask: Task<Void, Never>?
    private var subscription: AnyCancellable?

    init(store: AIServiceStore) {
        self.store = store
        profile = store.profile
        allowsSending = store.configuration.isUsable
        subscription = store.$revision.dropFirst().sink { [weak self] _ in
            self?.reload()
        }
    }

    var hasPendingTokenDraft: Bool {
        !tokenDraft.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty
    }

    var hasKey: Bool { store.hasCredential(for: profile) }
    var canTest: Bool {
        guard !store.busy, feedback != .testing, profile.normalized != nil else { return false }
        return profile.isLocal || hasPendingTokenDraft || hasKey
    }
    var canSave: Bool {
        !store.isManaged && canTest && allowsSending &&
            (hasPendingTokenDraft || profile != store.profile || !store.configuration.isUsable)
    }

    var tokenFieldPlaceholder: String {
        if hasKey { return "已保存，输入新密钥可替换" }
        if profile.isLocal { return "本机服务可留空" }
        let provider = switch profile.baseURL?.host {
        case "api.deepseek.com": "DeepSeek"
        case "api.anthropic.com": "Anthropic"
        case "api.openai.com": "OpenAI"
        default: "此服务"
        }
        return "粘贴" + provider + " 的 API Key"
    }

    var canMigrate: Bool {
        !store.isManaged && store.hasLegacyCredential && !hasPendingTokenDraft &&
            profile.normalized != nil && profile.account == store.legacyProfile.account
    }

    func switchProfile(_ target: AIServiceProfile) {
        guard !store.isManaged else { return }
        resetTest()
        profile = target
        tokenDraft = ""
        revealToken = false
        allowsSending = target.account == store.profile.account && store.configuration.isUsable
    }

    func selectProvider(_ provider: LingobarAIProvider) {
        guard provider != profile.provider else { return }
        switchProfile(store.lastProfile(for: provider))
    }

    func updateAddress(_ address: String) {
        guard address != profile.address else { return }
        var next = profile
        next.address = address
        switchProfile(next)
    }

    func updateModel(_ model: String) {
        guard !store.isManaged else { return }
        resetTest()
        profile.model = model
    }

    func updateToken(_ value: String) {
        guard !store.isManaged else { return }
        resetTest()
        tokenDraft = value
    }

    func resetTest() {
        testTask?.cancel()
        testTask = nil
        feedback = .idle
    }

    func reload() {
        resetTest()
        profile = store.profile
        tokenDraft = ""
        revealToken = false
        allowsSending = store.configuration.isUsable
    }

    func testConnection(
        send: @escaping @Sendable (AIProviderConfiguration) async throws -> String = {
            try await OpenAICompatibleClient(configuration: $0).testConnection()
        }
    ) {
        guard canTest else { return }
        feedback = .testing
        let revision = store.revision
        testTask = Task { [weak self, profile, tokenDraft, store] in
            do {
                let config = try await store.configurationForTest(profile, token: tokenDraft)
                guard !Task.isCancelled, revision == store.revision else { return }
                _ = try await send(config)
                guard !Task.isCancelled, revision == store.revision else { return }
                self?.feedback = .success("模型已响应测试。这次只发送了 ping。")
            } catch {
                guard !Task.isCancelled, revision == store.revision else { return }
                self?.feedback = .failure(Self.message(for: error))
            }
        }
    }

    func save(migrate: Bool = false) async {
        guard migrate ? (canMigrate && allowsSending) : canSave else { return }
        resetTest()
        do {
            try await store.save(profile, token: tokenDraft, migrateLegacy: migrate)
            reload()
            feedback = .success(migrate ? "已转存到钥匙串，旧密钥副本已清除。" : "已保存。可以测试连接或返回学习首页。")
        } catch {
            feedback = .failure(Self.message(for: error))
        }
    }

    func clear() async {
        resetTest()
        do {
            try await store.removeCredential(for: profile)
            reload()
            feedback = .success("已移除此地址的密钥。")
        } catch {
            feedback = .failure("未能移除密钥。请检查钥匙串权限后重试。")
        }
    }

    static func message(for error: Error) -> String {
        if error is CredentialError { return "无法读取或保存密钥。请检查钥匙串权限，或重新输入密钥。" }
        if case let OpenAICompatibleError.server(code, _) = error {
            switch code {
            case 401, 403: return "验证失败。请检查服务地址、密钥和模型权限。"
            case 404: return "找不到接口或模型。请检查服务地址和模型名称。"
            case 429: return "请求过多或额度不足。请稍后重试或检查服务余额。"
            case 300..<400: return "服务返回了重定向。请填写服务商提供的最终接口地址。"
            case 500...599: return "服务暂时不可用，请稍后重试。"
            default: return "服务未接受请求（HTTP \(code)）。请检查模型和接口地址。"
            }
        }
        if error is URLError { return "连接失败。请检查网络和服务地址后重试。" }
        return "未收到有效的模型回复。请检查模型是否兼容。"
    }
}
