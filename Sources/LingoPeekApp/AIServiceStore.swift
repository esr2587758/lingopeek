import Foundation
import LingobarCore

struct AIServiceProfile: Equatable, Codable, Sendable {
    var provider: LingobarAIProvider
    var address: String
    var model: String

    init(provider: LingobarAIProvider, address: String? = nil, model: String? = nil) {
        self.provider = provider
        self.address = address ?? provider.defaultBaseURLString
        self.model = model ?? provider.defaultModel
    }

    var baseURL: URL? { AIProviderConfiguration.baseURL(from: address) }
    var isLocal: Bool { baseURL.map(AIProviderConfiguration.isLoopback) ?? false }
    var account: String? { baseURL.map { provider.rawValue + "|" + $0.absoluteString } }

    func configuration(token: String) -> AIProviderConfiguration {
        AIProviderConfiguration(apiToken: token, baseURLString: address, model: model)
    }

    var normalized: AIServiceProfile? {
        guard let baseURL, !model.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty else { return nil }
        return AIServiceProfile(provider: provider, address: baseURL.absoluteString,
                                model: model.trimmingCharacters(in: .whitespacesAndNewlines))
    }
}

/// Only a committed profile may supply credentials to the language bar.
/// Editing an address in either settings window has no effect on active requests.
@MainActor
final class AIServiceStore: ObservableObject {
    static let shared: AIServiceStore = {
        let isolated = AppSettings.usesIsolatedUITestData
        let vault: any ServiceCredentials = isolated
            ? TemporaryServiceCredentials()
            : LocalTokenStore(bundleID: Bundle.main.bundleIdentifier ?? "com.lingopeek.LingoPeek")
        let defaults = isolated ? UserDefaults(suiteName: "com.lingopeek.fixture." + UUID().uuidString)! : .standard
        return AIServiceStore(defaults: defaults, vault: vault,
                              environment: AppDistribution.isStore ? [:] : ProcessInfo.processInfo.environment,
                              isPreview: AppSettings.isLearningPreview)
    }()

    private static let profileKey = "Lingobar.ai.profiles"
    private static let currentKey = "Lingobar.ai.currentProfile"
    private static let legacyKey = "aiAPIToken"
    private static let pausedKey = "Lingobar.ai.paused"
    static let didChange = Notification.Name("Lingobar.activeAIServiceDidChange")
    private let defaults: UserDefaults
    private let vault: any ServiceCredentials
    private var activeToken = ""
    private struct Registration: Codable {
        let profile: AIServiceProfile
        let requiresKey: Bool
    }
    private var profiles: [Registration]
    private(set) var hasSavedProfile: Bool
    let isManaged: Bool
    @Published private(set) var profile: AIServiceProfile
    @Published private(set) var hasLegacyCredential: Bool
    @Published private(set) var paused: Bool
    @Published private(set) var busy = false
    @Published private(set) var loadFailed = false
    @Published private(set) var revision = 0

    init(defaults: UserDefaults, vault: any ServiceCredentials,
         environment: [String: String] = [:], isPreview: Bool = false) {
        self.defaults = defaults
        self.vault = vault
        let provider = defaults.string(forKey: AppSettings.aiProviderKey).flatMap(LingobarAIProvider.init(rawValue:))
            ?? .openAICompatible
        profiles = defaults.data(forKey: Self.profileKey)
            .flatMap { try? JSONDecoder().decode([Registration].self, from: $0) }?.filter { $0.profile.normalized == $0.profile } ?? []
        let legacy = AIServiceProfile(provider: provider,
                                      address: defaults.string(forKey: AppSettings.baseURLKey),
                                      model: defaults.string(forKey: AppSettings.modelKey))
        let saved = defaults.data(forKey: Self.currentKey)
            .flatMap { try? JSONDecoder().decode(AIServiceProfile.self, from: $0) }?.normalized
        hasSavedProfile = saved != nil && profiles.contains { $0.profile == saved }
        profile = saved ?? legacy
        hasLegacyCredential = defaults.object(forKey: Self.legacyKey) != nil
        paused = defaults.bool(forKey: Self.pausedKey)
        func value(_ key: String) -> String? {
            guard let result = environment[key]?.trimmingCharacters(in: .whitespacesAndNewlines),
                  !result.isEmpty else { return nil }
            return result
        }
        if isPreview {
            isManaged = true
            profile = AIServiceProfile(provider: .openAICompatible, address: "https://learning-preview.invalid/v1", model: "learning-preview")
            activeToken = "offline-preview"
        } else if let key = value("AI_API_TOKEN") {
            // An unscoped environment key must never inherit a saved custom URL.
            isManaged = true
            profile = AIServiceProfile(provider: .openAICompatible, address: value("AI_BASE_URL") ?? "",
                                       model: value("AI_MODEL") ?? "")
            activeToken = key
        } else if let key = value("DEEPSEEK_API_KEY") {
            isManaged = true
            profile = AIServiceProfile(provider: .openAICompatible, address: value("DEEPSEEK_BASE_URL"),
                                       model: value("DEEPSEEK_MODEL"))
            activeToken = key
        } else if let address = value("AI_BASE_URL") {
            isManaged = true
            profile = AIServiceProfile(provider: .openAICompatible, address: address, model: value("AI_MODEL") ?? "")
        } else {
            isManaged = false
        }
        if isManaged { paused = false }
    }

    var configuration: AIProviderConfiguration {
        let registered = profiles.first { $0.profile == profile }
        if paused || loadFailed || (!isManaged && (!hasSavedProfile ||
            (activeToken.isEmpty && registered?.requiresKey != false))) {
            return AIProviderConfiguration(apiToken: "", baseURLString: "", model: profile.model)
        }
        return profile.configuration(token: activeToken)
    }

    var hasStoredProfile: Bool { hasSavedProfile || hasLegacyCredential }
    var savedCustomProfiles: [AIServiceProfile] { profiles.map(\.profile).filter { $0.provider == .openAICompatible } }
    var hasActiveToken: Bool { !activeToken.isEmpty }
    var legacyProfile: AIServiceProfile {
        let provider = defaults.string(forKey: AppSettings.aiProviderKey).flatMap(LingobarAIProvider.init(rawValue:))
            ?? .openAICompatible
        return AIServiceProfile(provider: provider, address: defaults.string(forKey: AppSettings.baseURLKey),
                                model: defaults.string(forKey: AppSettings.modelKey))
    }

    func lastProfile(for provider: LingobarAIProvider) -> AIServiceProfile {
        profiles.first { $0.profile.provider == provider }?.profile ?? AIServiceProfile(provider: provider)
    }

    func hasCredential(for target: AIServiceProfile) -> Bool {
        guard let account = target.account else { return false }
        if account == profile.account && hasActiveToken { return true }
        return profiles.contains { $0.profile.account == account && $0.requiresKey }
    }

    func prepare() async {
        guard !isManaged, !busy, !paused, hasSavedProfile, let account = profile.account,
              hasCredential(for: profile) else { return }
        busy = true
        defer { busy = false }
        do {
            activeToken = try await vault.read(for: account) ?? ""
            loadFailed = activeToken.isEmpty
        } catch {
            activeToken = ""
            loadFailed = true
        }
        revision += 1
        NotificationCenter.default.post(name: AppSettings.settingsDidChangeNotification, object: nil)
    }

    private func existingKey(for account: String) async throws -> String {
        guard let token = try await vault.read(for: account), !token.isEmpty else { throw CredentialError.missing }
        return token
    }

    func configurationForTest(_ draft: AIServiceProfile, token: String) async throws -> AIProviderConfiguration {
        guard !busy else { throw CredentialError.busy }
        if isManaged {
            guard draft == profile, token.isEmpty, configuration.isUsable else { throw CredentialError.invalidValue }
            return configuration
        }
        guard let target = draft.normalized, let account = target.account else { throw CredentialError.invalidValue }
        var key = token.trimmingCharacters(in: .whitespacesAndNewlines)
        if key.isEmpty, hasCredential(for: target) {
            key = try await existingKey(for: account)
        }
        let result = target.configuration(token: key)
        guard result.isUsable else { throw CredentialError.missing }
        return result
    }

    func save(_ draft: AIServiceProfile, token: String, migrateLegacy: Bool = false) async throws {
        guard !isManaged, !busy else { throw CredentialError.busy }
        guard let target = draft.normalized, let account = target.account else { throw CredentialError.invalidValue }
        var key = token.trimmingCharacters(in: .whitespacesAndNewlines)
        if migrateLegacy {
            guard key.isEmpty, hasLegacyCredential, account == legacyProfile.account,
                  let legacy = defaults.string(forKey: Self.legacyKey)?.trimmingCharacters(in: .whitespacesAndNewlines),
                  !legacy.isEmpty else { throw CredentialError.invalidValue }
            key = legacy
        }
        busy = true
        defer { busy = false }
        if !key.isEmpty {
            try await replaceKey(key, for: account, profile: target)
        } else if hasCredential(for: target) {
            key = try await existingKey(for: account)
        }
        guard target.configuration(token: key).isUsable else { throw CredentialError.missing }
        let updated = [Registration(profile: target, requiresKey: !key.isEmpty)] +
            profiles.filter { $0.profile.account != account }
        defaults.set(try JSONEncoder().encode(updated), forKey: Self.profileKey)
        defaults.set(try JSONEncoder().encode(target), forKey: Self.currentKey)
        profiles = updated
        hasSavedProfile = true
        profile = target
        activeToken = key
        paused = false
        defaults.removeObject(forKey: Self.pausedKey)
        loadFailed = false
        // A successful, verified replacement for this exact endpoint supersedes the old unbound value.
        if hasLegacyCredential && account == legacyProfile.account && !key.isEmpty { discardLegacy() }
        publishChange()
    }

    private func replaceKey(_ value: String, for account: String, profile target: AIServiceProfile) async throws {
        let previous = try await vault.read(for: account)
        try await vault.write(value, for: account)
        do {
            guard try await vault.read(for: account) == value else { throw CredentialError.unavailable }
        } catch {
            // A failed verification must not silently rotate an active credential on restart.
            do {
                if let previous {
                    try await vault.write(previous, for: account)
                } else {
                    try await vault.remove(for: account)
                }
            } catch {
                // Keep an unverified item discoverable for removal but never activate it.
                profiles.removeAll { $0.profile.account == account }
                profiles.append(Registration(profile: target, requiresKey: true))
                defaults.set(try JSONEncoder().encode(profiles), forKey: Self.profileKey)
                if profile.account == account {
                    activeToken = ""
                    paused = true
                    loadFailed = true
                    defaults.set(true, forKey: Self.pausedKey)
                }
                publishChange()
            }
            throw CredentialError.unavailable
        }
    }

    func discardLegacy() {
        guard !isManaged else { return }
        defaults.removeObject(forKey: Self.legacyKey)
        hasLegacyCredential = false
    }

    func pause() {
        guard !isManaged, !busy else { return }
        activeToken = ""
        paused = true
        defaults.set(true, forKey: Self.pausedKey)
        publishChange()
    }

    func removeCredential(for target: AIServiceProfile) async throws {
        guard !isManaged, !busy, let account = target.account else { throw CredentialError.busy }
        busy = true
        defer { busy = false }
        try await vault.remove(for: account)
        // Do not automatically activate another provider when a key is cleared.
        if profile.account == account {
            hasSavedProfile = false
            activeToken = ""
            loadFailed = false
            paused = true
            defaults.set(true, forKey: Self.pausedKey)
        }
        if legacyProfile.account == account { discardLegacy() }
        profiles.removeAll { $0.profile.account == account }
        defaults.set(try JSONEncoder().encode(profiles), forKey: Self.profileKey)
        publishChange()
    }

    private func publishChange() {
        revision += 1
        NotificationCenter.default.post(name: Self.didChange, object: self)
        NotificationCenter.default.post(name: AppSettings.settingsDidChangeNotification, object: nil)
    }
}
