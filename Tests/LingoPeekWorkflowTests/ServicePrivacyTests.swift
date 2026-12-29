import Foundation
import LingobarCore
import Testing
@testable import LingoPeekApp

@MainActor
struct ServicePrivacyTests {
    private let a = AIServiceProfile(provider: .openAICompatible, address: "https://a.invalid/v1", model: "first")
    private let b = AIServiceProfile(provider: .openAICompatible, address: "https://b.invalid/v1", model: "second")

    @Test
    func addressAndProviderChangesNeverReuseDraftOrOtherCredentials() async throws {
        let fixture = Fixture()
        defer { fixture.clean() }
        let store = fixture.store()
        try await store.save(a, token: "fixture-one")
        let editor = AIServiceEditor(store: store)
        editor.updateToken("unsaved-fixture")
        editor.revealToken = true
        editor.updateAddress(b.address)
        #expect(editor.tokenDraft.isEmpty)
        #expect(!editor.revealToken)
        #expect(!editor.allowsSending)
        #expect(!editor.canTest)
        #expect(!editor.canSave)
        #expect(store.configuration.normalizedBaseURL == a.baseURL)
        await #expect(throws: CredentialError.self) {
            _ = try await store.configurationForTest(b, token: "")
        }
        let changedPath = AIServiceProfile(provider: .openAICompatible, address: "https://a.invalid/second", model: "first")
        #expect(!store.hasCredential(for: changedPath))
        editor.updateToken("unsaved-second-fixture")
        editor.selectProvider(.openAI)
        #expect(editor.tokenDraft.isEmpty)
        #expect(!editor.hasKey)
        try await store.save(b, token: "fixture-two")
        let config = try await store.configurationForTest(a, token: "")
        #expect(config.normalizedAPIToken == "fixture-one")
        #expect(store.configuration.normalizedAPIToken == "fixture-two")
        let restored = fixture.store()
        await restored.prepare()
        #expect(restored.configuration.normalizedAPIToken == "fixture-two")
        try await restored.removeCredential(for: b)
        let afterRemoval = fixture.store()
        await afterRemoval.prepare()
        #expect(!afterRemoval.configuration.isUsable)
        #expect(afterRemoval.profile == b)
        #expect(afterRemoval.hasCredential(for: a))
        #expect(!afterRemoval.hasCredential(for: b))
        #expect(fixture.defaults.string(forKey: "aiAPIToken") == nil)
    }

    @Test
    func transferIsExplicitAndRequiresSuccessfulReadBackAtOriginalAddress() async throws {
        let fixture = Fixture()
        defer { fixture.clean() }
        fixture.defaults.set("legacy-fixture", forKey: "aiAPIToken")
        fixture.defaults.set(a.address, forKey: AppSettings.baseURLKey)
        fixture.defaults.set(a.model, forKey: AppSettings.modelKey)
        let store = fixture.store()
        await store.prepare()
        #expect(store.hasLegacyCredential)
        #expect(!store.configuration.isUsable)
        await #expect(throws: CredentialError.self) {
            try await store.save(self.b, token: "", migrateLegacy: true)
        }
        await fixture.vault.fail(.write)
        await #expect(throws: CredentialError.self) {
            try await store.save(self.a, token: "", migrateLegacy: true)
        }
        await fixture.vault.fail(.read)
        await #expect(throws: CredentialError.self) {
            try await store.save(self.a, token: "", migrateLegacy: true)
        }
        #expect(fixture.defaults.string(forKey: "aiAPIToken") == "legacy-fixture")
        #expect(!store.configuration.isUsable)
        await fixture.vault.fail(nil)
        try await store.save(a, token: "", migrateLegacy: true)
        #expect(fixture.defaults.string(forKey: "aiAPIToken") == nil)
        #expect(store.configuration.normalizedAPIToken == "legacy-fixture")
        await fixture.vault.fail(.remove)
        await #expect(throws: CredentialError.self) { try await store.removeCredential(for: self.a) }
        #expect(store.hasCredential(for: a))
        await fixture.vault.fail(.read)
        let relaunched = fixture.store()
        await relaunched.prepare()
        #expect(relaunched.loadFailed)
        #expect(!relaunched.configuration.isUsable)
        await fixture.vault.fail(nil)
        await relaunched.prepare()
        #expect(relaunched.configuration.isUsable)
        #expect(!relaunched.loadFailed)
        try await relaunched.removeCredential(for: a)
        #expect(!fixture.store().configuration.isUsable)
        #expect(!fixture.store().hasLegacyCredential)
    }

    @Test
    func managedKeysDoNotMixWithDiskOrOtherEnvironmentGroups() async throws {
        let fixture = Fixture()
        defer { fixture.clean() }
        try await fixture.store().save(a, token: "disk-fixture")
        let partial = fixture.store(["AI_API_TOKEN": "unscoped", "DEEPSEEK_BASE_URL": b.address])
        #expect(!partial.configuration.isUsable)
        let managed = fixture.store(["AI_BASE_URL": b.address, "AI_MODEL": b.model, "AI_API_TOKEN": "env-fixture"])
        #expect(managed.configuration.normalizedAPIToken == "env-fixture")
        #expect(managed.configuration.normalizedBaseURL == b.baseURL)
        await #expect(throws: CredentialError.self) { try await managed.save(self.a, token: "ignored") }
        await #expect(throws: CredentialError.self) { try await managed.removeCredential(for: self.a) }
        let other = fixture.store(["DEEPSEEK_API_KEY": "fixture", "AI_BASE_URL": b.address])
        #expect(other.configuration.normalizedBaseURL?.host == "api.deepseek.com")
        let restarted = fixture.store()
        await restarted.prepare()
        #expect(restarted.configuration.normalizedAPIToken == "disk-fixture")
    }

    @Test
    func inactiveAndRevokedServicesDoNotSendEvenOnLoopback() async throws {
        let fixture = Fixture()
        defer { fixture.clean() }
        let store = fixture.store()
        let local = AIServiceProfile(provider: .openAICompatible, address: "http://127.0.0.1:9000/v1", model: "local")
        let editor = AIServiceEditor(store: store)
        editor.switchProfile(local)
        #expect(!editor.canSave)
        await editor.save()
        #expect(!store.configuration.isUsable)
        editor.allowsSending = true
        await editor.save()
        #expect(store.configuration.isUsable)
        store.pause()
        #expect(!store.configuration.isUsable)
        let restored = fixture.store()
        await restored.prepare()
        #expect(!restored.configuration.isUsable)
        #expect(restored.paused)
        try await restored.save(a, token: "remote-fixture")
        #expect(restored.configuration.isUsable)
        restored.pause()
        #expect(!restored.configuration.isUsable)
        let final = fixture.store()
        await final.prepare()
        #expect(!final.configuration.isUsable)
        #expect(final.hasCredential(for: a))
    }

    @Test
    func responseBodiesAreNeverDisplayedAndAChangedDraftCancelsTheResult() async throws {
        let fixture = Fixture()
        defer { fixture.clean() }
        let store = fixture.store()
        let editor = AIServiceEditor(store: store)
        editor.switchProfile(a)
        editor.updateToken("redaction-fixture")
        editor.testConnection { _ in "redaction-fixture" }
        let deadline = ContinuousClock.now + .seconds(2)
        while editor.feedback == .testing && ContinuousClock.now < deadline {
            try await Task.sleep(for: .milliseconds(10))
        }
        #expect(!String(describing: editor.feedback).contains("redaction-fixture"))
        if case .success = editor.feedback {} else { Issue.record("Missing success state") }
        editor.testConnection { _ in
            try? await Task.sleep(for: .milliseconds(80))
            return "stale"
        }
        editor.updateAddress(b.address)
        try await Task.sleep(for: .milliseconds(120))
        #expect(editor.feedback == .idle)
        let error = OpenAICompatibleError.server(statusCode: 401, message: "redaction-fixture")
        #expect(!AIServiceEditor.message(for: error).contains("redaction-fixture"))
        #expect(!error.localizedDescription.contains("redaction-fixture"))
        #expect(!store.configuration.isUsable)
    }

    @Test
    func rebootNeverDowngradesAnAuthenticatedLocalEndpointToKeyless() async throws {
        let fixture = Fixture()
        defer { fixture.clean() }
        let local = AIServiceProfile(provider: .openAICompatible, address: "http://localhost:11111/v1", model: "test")
        try await fixture.store().save(local, token: "local-credential")
        let restored = fixture.store()
        let editor = AIServiceEditor(store: restored)
        #expect(!restored.configuration.isUsable)
        #expect(!editor.allowsSending)
        await fixture.vault.fail(.read)
        await restored.prepare()
        #expect(restored.loadFailed)
        #expect(!restored.configuration.isUsable)
        await fixture.vault.fail(nil)
        await restored.prepare()
        #expect(editor.allowsSending)
        #expect(restored.configuration.normalizedAPIToken == "local-credential")
        let other = AIServiceEditor(store: restored)
        editor.testConnection { _ in
            try await Task.sleep(for: .milliseconds(100))
            return "stale"
        }
        restored.pause()
        #expect(editor.feedback == .idle)
        #expect(!other.allowsSending)
        await fixture.vault.erase()
        await #expect(throws: CredentialError.self) { try await restored.save(local, token: "") }
        await #expect(throws: CredentialError.self) {
            _ = try await restored.configurationForTest(local, token: "")
        }
        fixture.defaults.set("http://localhost:3000/v1", forKey: AppSettings.baseURLKey)
        fixture.defaults.set(Data("incomplete".utf8), forKey: "Lingobar.ai.currentProfile")
        fixture.defaults.removeObject(forKey: "Lingobar.ai.paused")
        let corrupted = fixture.store()
        await corrupted.prepare()
        #expect(!corrupted.configuration.isUsable)
    }

    @Test
    func failedReadbackRestoresThePreviousKeyWithoutKeepingAnUnverifiedItem() async throws {
        let fixture = Fixture()
        defer { fixture.clean() }
        let store = fixture.store()
        try await store.save(a, token: "original")
        await fixture.vault.fail(.readAfterWrite)
        await #expect(throws: CredentialError.self) { try await store.save(self.a, token: "replacement") }
        await #expect(throws: CredentialError.self) { try await store.save(self.b, token: "unverified") }
        await fixture.vault.fail(nil)
        let restored = fixture.store()
        await restored.prepare()
        #expect(restored.configuration.normalizedAPIToken == "original")
        #expect(try await fixture.vault.read(for: #require(b.account)) == nil)
    }

    @Test
    func endpointsAndProviderFieldsFollowTheActualRecipient() throws {
        for endpoint in ["http://a.invalid/v1", "https://user:pass@a.invalid", "https://a.invalid?a=1",
                         "https://a.invalid/#test", "https://a.invalid/../api", "https://a.invalid:99999/v1",
                         "http://localhost.example.invalid:88", "file:///tmp/invalid"] {
            #expect(AIProviderConfiguration.baseURL(from: endpoint) == nil)
        }
        #expect(AIProviderConfiguration.baseURL(from: " HTTPS://A.INVALID:443/v1/ ") == a.baseURL)
        for endpoint in ["http://localhost:11434/v1", "http://127.0.0.1:1234", "http://[::1]:8080"] {
            let config = AIProviderConfiguration(apiToken: "", baseURLString: endpoint, model: "local")
            let request = try OpenAICompatibleRequestFactory.request(configuration: config, system: "test", user: "test")
            #expect(request.value(forHTTPHeaderField: "Authorization") == nil)
        }
        let claude = AIServiceProfile(provider: .claudeAnthropic).configuration(token: "fixture")
        let deepSeek = AIServiceProfile(provider: .openAICompatible).configuration(token: "fixture")
        let custom = AIProviderConfiguration(apiToken: "fixture", baseURLString: a.address, model: "deepseek-flash")
        func payload(_ config: AIProviderConfiguration, ping: Bool) throws -> OpenAIChatRequest {
            let request = try ping
                ? OpenAICompatibleRequestFactory.connectivityTestRequest(configuration: config)
                : OpenAICompatibleRequestFactory.request(configuration: config, system: "json", user: "fixture")
            return try JSONDecoder().decode(OpenAIChatRequest.self, from: #require(request.httpBody))
        }
        for ping in [true, false] {
            let request = try payload(claude, ping: ping)
            #expect(request.temperature == nil)
            #expect(request.responseFormat == nil)
            #expect(try payload(deepSeek, ping: ping).thinking?.type == "disabled")
            #expect(try payload(custom, ping: ping).thinking == nil)
        }
    }
}

@MainActor
private struct Fixture {
    let name = "com.lingopeek.test.services." + UUID().uuidString
    let defaults: UserDefaults
    let vault = TestVault()
    init() { defaults = UserDefaults(suiteName: name)! }
    func clean() { defaults.removePersistentDomain(forName: name) }
    func store(_ environment: [String: String] = [:]) -> AIServiceStore {
        AIServiceStore(defaults: defaults, vault: vault, environment: environment)
    }
}

private actor TestVault: ServiceCredentials {
    enum Failure { case read, write, remove, readAfterWrite }
    private var failedReadAccount: String?
    private var failure: Failure?
    private var entries: [String: String] = [:]
    func fail(_ value: Failure?) { failure = value; failedReadAccount = nil }
    func erase() { entries = [:] }
    func read(for account: String) throws -> String? {
        if failure == .read || failedReadAccount == account { throw CredentialError.unavailable }
        return entries[account]
    }
    func write(_ value: String, for account: String) throws {
        if failure == .write { throw CredentialError.unavailable }
        entries[account] = value
        if failure == .readAfterWrite { failedReadAccount = account }
    }
    func remove(for account: String) throws {
        if failure == .remove { throw CredentialError.unavailable }
        entries[account] = nil
    }
}
