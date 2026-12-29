import AppKit

@MainActor
final class AppDelegate: NSObject, NSApplicationDelegate {
    private var controller: LingobarController?
    private var appUpdater: AppUpdater?

    static func shouldShowWelcome(
        defaults: UserDefaults, hasSetup: Bool, hasLibrary: Bool, isTesting: Bool
    ) -> Bool {
        let key = "Lingobar.didOfferFirstLesson"
        guard !isTesting, !defaults.bool(forKey: key) else { return false }
        defaults.set(true, forKey: key)
        return !hasSetup && !hasLibrary
    }

    func applicationDidFinishLaunching(_ notification: Notification) {
        #if LINGOPEEK_APP_STORE
        NSApp.setActivationPolicy(.regular)
        let controller = LingobarController()
        self.controller = controller
        controller.start(openHubOnLaunch: .home)
        NSApp.servicesProvider = self
        Task { await AIServiceStore.shared.prepare() }
        #else
        if AppSettings.usesIsolatedUITestData,
           ProcessInfo.processInfo.environment["LINGOPEEK_UI_TEST_RESET_SETTINGS"] == "1" {
            AppSettings.resetForUITesting()
        }

        if let snapshotPath = ProcessInfo.processInfo.environment["LINGOPEEK_RENDER_SETTINGS_SNAPSHOT"] {
            renderSettingsSnapshotAndTerminate(snapshotPath)
            return
        }

        let environment = ProcessInfo.processInfo.environment
        if environment["LINGOPEEK_UI_TEST_REPORT_AX_TRUST"] == "1", AppSettings.usesIsolatedUITestData {
            fputs("Desktop QA accessibility trusted: \(AppSettings.isAccessibilityPermissionGranted)\n", stderr)
        }
        let openSettingsOnLaunch = environment["LINGOPEEK_OPEN_SETTINGS"] == "1"
        let openHubOnLaunch = environment["LINGOPEEK_OPEN_HUB"] == "1"
        let hubLaunchSection = LingobarHubSection(rawValue: environment["LINGOPEEK_OPEN_HUB_SECTION"] ?? "")
        let uiTestMode = ProcessInfo.processInfo.environment["LINGOPEEK_UI_TEST_MODE"] == "1"
        let showWelcome = Self.shouldShowWelcome(
            defaults: .standard,
            hasSetup: AIServiceStore.shared.hasStoredProfile || AppSettings.aiConfiguration.isUsable,
            hasLibrary: ["history.json", "phrases.json", "learning-review.json"].contains {
                FileManager.default.fileExists(atPath: AppSettings.learningDataDirectory.appending(path: $0).path)
            },
            isTesting: uiTestMode || AppSettings.isLearningPreview || AppSettings.usesGrammarFixture
        )
        let service = AIServiceStore.shared
        let needsMigration = service.hasLegacyCredential && !service.isManaged && !service.hasActiveToken
            && !openHubOnLaunch && !uiTestMode && !service.hasSavedProfile
        let launchHubSection = openSettingsOnLaunch || needsMigration
            ? LingobarHubSection.settings
            : (openHubOnLaunch || AppSettings.isLearningPreview || showWelcome ? (hubLaunchSection ?? .home) : nil)
        NSApp.setActivationPolicy(openHubOnLaunch || openSettingsOnLaunch || AppSettings.isLearningPreview || uiTestMode ? .regular : .accessory)
        let appUpdater = AppUpdater()
        self.appUpdater = appUpdater
        controller = LingobarController(appUpdater: appUpdater)
        controller?.start(openSettingsOnLaunch: openSettingsOnLaunch, openHubOnLaunch: needsMigration ? nil : launchHubSection)
        if needsMigration { controller?.showAISettings() }
        Task { await service.prepare() }
        #endif
    }

    func applicationShouldHandleReopen(_ sender: NSApplication, hasVisibleWindows flag: Bool) -> Bool {
        if !flag { controller?.showHub() }
        return true
    }

    func applicationWillTerminate(_ notification: Notification) {
        controller?.stop()
        AppSettings.isolatedPasteboard?.releaseGlobally()
    }

    #if !LINGOPEEK_APP_STORE
    @MainActor
    private func renderSettingsSnapshotAndTerminate(_ snapshotPath: String) {
        NSApp.setActivationPolicy(.prohibited)
        DispatchQueue.main.async {
            do {
                try SettingsSnapshotRenderer.render(to: URL(fileURLWithPath: snapshotPath))
                NSApp.terminate(nil)
            } catch {
                fputs("Failed to render settings snapshot: \(error)\n", stderr)
                exit(1)
            }
        }
    }
    #else
    func showSettings() { controller?.showHubSettings() }
    func addExpression() { controller?.showNewExpression() }

    @objc(learnSelection:userData:error:)
    func learnSelection(_ pasteboard: NSPasteboard, userData: String?, error: AutoreleasingUnsafeMutablePointer<NSString?>) {
        guard let selection = pasteboard.string(forType: .string)?.trimmingCharacters(in: .whitespacesAndNewlines),
              !selection.isEmpty, let controller else {
            error.pointee = "请先选择要学习的英文。"
            return
        }
        guard controller.showNewExpression(selection) else {
            error.pointee = "请先处理 LingoPeek 中尚未保存的内容。"
            return
        }
    }
    #endif

}
