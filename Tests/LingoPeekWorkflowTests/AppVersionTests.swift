import AppKit
import Testing
@testable import LingoPeekApp

struct AppVersionTests {
    @Test
    func showsBundleVersionAndBuildInChinese() {
        #expect(AppVersion.displayString(version: " 9.8.7 ", build: "42\n", isPreview: false) == "版本 9.8.7 · 构建号 42")
        #expect(AppVersion.displayString(version: "9.8.7", build: nil, isPreview: false) == "版本 9.8.7")
        #expect(AppVersion.displayString(version: nil, build: "42", isPreview: false) == "构建号 42")
    }

    @Test
    func identifiesDevelopmentAndOfflinePreviewBuilds() {
        #expect(AppVersion.displayString(version: nil, build: " ", isPreview: false) == "开发版")
        #expect(AppVersion.displayString(version: nil, build: nil, isPreview: true) == "离线预览")
        #expect(AppVersion.displayString(version: "9.8.7", build: "42", isPreview: true) == "离线预览 · 版本 9.8.7 · 构建号 42")
    }

    @MainActor
    @Test(.enabled(if: ProcessInfo.processInfo.environment["LINGOPEEK_LEARNING_SCREENSHOTS"] != nil))
    func hubAboutChecksOnlyWhenRequested() throws {
        _ = NSApplication.shared.setActivationPolicy(.prohibited)
        let directory = FileManager.default.temporaryDirectory.appending(path: UUID().uuidString)
        defer { try? FileManager.default.removeItem(at: directory) }
        let state = LingobarHubState(learning: LearningSharedData(directory: directory))
        state.selectedSection = .collection
        state.selectedSettingsSectionID = .general
        var checks = 0
        state.onCheckForUpdates = { checks += 1 }
        let (window, _) = LearningSharedScreenshots.hosted(
            view: LingobarHubView(state: state, onClose: {}, onOpenAccessibility: {}, onRelaunch: { _ in }),
            size: NSSize(width: 920, height: 624)
        )
        defer { window.close() }
        window.setFrameOrigin(NSPoint(x: -2000, y: -2000))
        window.orderFrontRegardless()
        window.makeKey()
        try LearningSharedScreenshots.click(CGPoint(x: 70, y: 230), in: window)
        try #require(state.selectedSection == .corpus)
        try LearningSharedScreenshots.click(CGPoint(x: 70, y: 465), in: window)
        try #require(state.selectedSection == .settings)
        try LearningSharedScreenshots.click(CGPoint(x: 675, y: 80), in: window)
        try #require(state.selectedSettingsSectionID == .about)
        try LearningSharedScreenshots.hub("about-check-updates.png", state: state)
        #expect(checks == 0)
        try LearningSharedScreenshots.click(CGPoint(x: 832, y: 183), in: window)
        #expect(checks == 1)
    }
}
