import AppKit
import Carbon.HIToolbox
import LingobarCore
import SwiftUI

@MainActor
final class LingobarController: NSObject, NSWindowDelegate {
    private static let selectionPanelSize = NSSize(width: 720, height: 492)
    private static let grammarPanelSize = NSSize(width: 720, height: 812)
    private static let selectionLoadingPanelSize = NSSize(width: 720, height: 441)
    private static let inputEmptyPanelSize = NSSize(width: 720, height: 72)
    private static let inputLoadingPanelSize = NSSize(width: 720, height: 287)
    private static let inputResultPanelSize = NSSize(width: 720, height: 420)
    private static let selectionPollInterval: TimeInterval = 0.15
    private static let selectionSettleInterval: TimeInterval = 0.12
    private static let followUpPaneWidth: CGFloat = 420
    private static let followUpGap: CGFloat = 14
    private static let followUpMinimumHeight: CGFloat = 500
    private static let savedPanelOriginXKey = "Lingobar.savedPanelOriginX"
    private static let savedPanelOriginYKey = "Lingobar.savedPanelOriginY"

    private let viewModel: LingobarViewModel
    private let learning: LearningSharedData
    private let panelDefaults: UserDefaults
    #if !LINGOPEEK_APP_STORE
    private let selectionReader = SelectionReader()
    #endif
    private lazy var hubWindowController = LingobarHubWindowController(
        learning: learning,
        onRelaunch: { [weak self] item in self?.presentFromHub(item) },
        onDeleteLearningContent: { [weak self] text in
            guard let self, viewModel.discardLearningContent(matching: text) else { return }
            hide()
        },
        onCheckForUpdates: appUpdater?.checkForUpdatesAction,
        onLanguageAction: { [weak self] text, action in
            self?.presentStudyText(text, action: action)
        },
        onPreviewSelection: AppSettings.isLearningPreview ? { [weak self] selection in
            self?.presentPreviewSelection(selection)
        } : nil
    )
    private var panel: NSPanel?
    private var selectionBodyHeight: CGFloat = 300
    private var statusItem: NSStatusItem?
    #if !LINGOPEEK_APP_STORE
    private var hotKeyManager: HotKeyManager?
    #endif
    private var hotKeyObserver: NSObjectProtocol?
    private var settingsObserver: NSObjectProtocol?
    private var serviceObserver: NSObjectProtocol?
    private var appActivationObserver: NSObjectProtocol?
    private var workspaceActivationObserver: NSObjectProtocol?
    private var focusReturnApplication: NSRunningApplication?
    private weak var focusReturnWindow: NSWindow?
    private var registeredInputHotKey: LingobarHotKey?
    private var registeredSelectionHotKey: LingobarHotKey?
    private var selectionPollTimer: Timer?
    private var selectionEventMonitor: Any?
    private var selectionPresentationGate: SelectionLauncherPresentationGate
    private var emptySelectionPollCount = 0
    private var isPositioningProgrammatically = false
    private let appUpdater: AppUpdater?

    init(appUpdater: AppUpdater? = nil, panelDefaults: UserDefaults = .standard) {
        let learning = LearningSharedData()
        self.learning = learning
        let viewModel = LingobarViewModel(
            store: learning.phrases,
            historyStore: learning.history,
            learningLookupStore: learning.lookups
        )
        self.viewModel = viewModel
        self.appUpdater = appUpdater
        self.panelDefaults = panelDefaults
        selectionPresentationGate = SelectionLauncherPresentationGate(
            settleInterval: Self.selectionSettleInterval
        )
        super.init()
        viewModel.onLayoutChanged = { [weak self] in
            self?.resizePanelForCurrentState()
        }
    }

    func start(openSettingsOnLaunch: Bool = false, openHubOnLaunch: LingobarHubSection? = nil) {
        let workspace = NSWorkspace.shared
        rememberFocusReturnApplication(workspace.frontmostApplication)
        workspaceActivationObserver = workspace.notificationCenter.addObserver(
            forName: NSWorkspace.didActivateApplicationNotification,
            object: nil,
            queue: .main
        ) { [weak self] notification in
            let application = notification.userInfo?[NSWorkspace.applicationUserInfoKey] as? NSRunningApplication
            MainActor.assumeIsolated {
                self?.rememberFocusReturnApplication(application)
            }
        }
        updateStatusItemVisibility()
        #if !LINGOPEEK_APP_STORE
        if AppSettings.allowsDesktopInput {
            hotKeyManager = HotKeyManager()
            registerConfiguredHotKeys()
            startSelectionPolling()
        }
        hotKeyObserver = NotificationCenter.default.addObserver(
            forName: AppSettings.hotKeyDidChangeNotification,
            object: nil,
            queue: .main
        ) { [weak self] _ in
            Task { @MainActor in
                self?.registerConfiguredHotKeys()
            }
        }
    #endif
        serviceObserver = NotificationCenter.default.addObserver(
            forName: AIServiceStore.didChange, object: AIServiceStore.shared, queue: .main
        ) { [weak self] _ in
            MainActor.assumeIsolated { self?.viewModel.aiServiceDidChange() }
        }
        settingsObserver = NotificationCenter.default.addObserver(
            forName: AppSettings.settingsDidChangeNotification,
            object: nil,
            queue: .main
        ) { [weak self] _ in
            Task { @MainActor in
                self?.refreshRuntimeSettings()
            }
        }
        appActivationObserver = NotificationCenter.default.addObserver(
            forName: NSApplication.didBecomeActiveNotification,
            object: nil,
            queue: .main
        ) { [weak self] _ in
            Task { @MainActor in
                self?.refreshRuntimeSettings()
            }
        }
        if let openHubOnLaunch = openHubOnLaunch ?? (openSettingsOnLaunch ? .settings : nil) {
            DispatchQueue.main.async { [weak self] in
                self?.hubWindowController.show(section: openHubOnLaunch)
            }
            return
        }
        #if !LINGOPEEK_APP_STORE
        if ProcessInfo.processInfo.environment["LINGOPEEK_UI_TEST_INPUT"] == "1" {
            DispatchQueue.main.async { [weak self] in
                self?.presentInputWorkflow()
            }
        } else if let uiTestSelection = uiTestSelection,
                  !uiTestSelection.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty {
            DispatchQueue.main.async { [weak self] in
                self?.presentUITestSelection(uiTestSelection)
            }
        }
        #endif
    }

    func stop() {
        PronunciationPlayer.shared.stopAll()
        viewModel.stopPronunciation()
    #if !LINGOPEEK_APP_STORE
        hotKeyManager?.unregister()
        registeredInputHotKey = nil
        registeredSelectionHotKey = nil
        stopSelectionMonitoring()
        if let hotKeyObserver {
            NotificationCenter.default.removeObserver(hotKeyObserver)
            self.hotKeyObserver = nil
        }
    #endif
        if let settingsObserver {
            NotificationCenter.default.removeObserver(settingsObserver)
            self.settingsObserver = nil
        }
        if let serviceObserver {
            NotificationCenter.default.removeObserver(serviceObserver)
            self.serviceObserver = nil
        }
        if let appActivationObserver {
            NotificationCenter.default.removeObserver(appActivationObserver)
            self.appActivationObserver = nil
        }
        if let workspaceActivationObserver {
            NSWorkspace.shared.notificationCenter.removeObserver(workspaceActivationObserver)
            self.workspaceActivationObserver = nil
        }
        focusReturnApplication = nil
        focusReturnWindow = nil
        removeStatusItem()
    }

    private func refreshRuntimeSettings() {
        viewModel.actions = AppSettings.actionDescriptors
        viewModel.setupGateStatus = AppSettings.setupGateStatus
        updateStatusItemVisibility()
    }

    func toggle() {
        guard let panel else {
            present()
            return
        }
        panel.isVisible ? hide() : present()
    }

    #if !LINGOPEEK_APP_STORE
    func present() {
        if AppSettings.isLearningPreview {
            hubWindowController.show()
            return
        }
        presentSelectionWorkflow(captureSelectionByCopying: true)
    }

    private func presentInputFromHotKey() {
        presentInputWorkflow()
    }

    private func presentSelectionFromHotKey() {
        presentSelectionWorkflow(captureSelectionByCopying: true)
    }

    private var uiTestSelection: String? {
        ProcessInfo.processInfo.environment["LINGOPEEK_UI_TEST_SELECTION"]
            ?? UserDefaults.standard.string(forKey: "LINGOPEEK_UI_TEST_SELECTION")
    }

    private func presentUITestSelection(_ selection: String) {
        if ProcessInfo.processInfo.environment["LINGOPEEK_UI_TEST_LAUNCHER"] == "1" {
            viewModel.presentSelectionLauncher(selection: selection, sourceAppName: "UI Test")
            let panel = ensurePanel()
            panel.setContentSize(contentSize)
            if AppSettings.usesIsolatedUITestData {
                position(panel)
                show(panel)
            } else {
                positionLauncher(panel)
                showLauncher(panel)
            }
            return
        }
        viewModel.present(selection: selection, sourceAppName: "UI Test")
        if LanguageAction.grammar.isAvailable(for: selection) {
            viewModel.perform(.grammar)
        }
        let panel = ensurePanel()
        panel.setContentSize(contentSize)
        position(panel)
        show(panel)
    }

    #else
    func present() { showHub() }
    #endif
    private func presentPreviewSelection(_ selection: String) {
        viewModel.presentSelectionLauncher(selection: selection, sourceAppName: "离线示例")
        let panel = ensurePanel()
        panel.setContentSize(contentSize)
        position(panel)
        show(panel)
    }

    #if !LINGOPEEK_APP_STORE
    private func registerConfiguredHotKeys() {
        let inputHotKey = AppSettings.inputHotKey
        if inputHotKey != registeredInputHotKey {
            let status = hotKeyManager?.register(inputHotKey, id: 1) { [weak self] in
                Task { @MainActor in
                    self?.presentInputFromHotKey()
                }
            } ?? noErr
            if status == noErr {
                registeredInputHotKey = inputHotKey
            } else if let registeredInputHotKey {
                AppSettings.saveInputHotKey(registeredInputHotKey)
            }
        }

        let selectionHotKey = AppSettings.selectionHotKey
        if selectionHotKey != registeredSelectionHotKey {
            let status = hotKeyManager?.register(selectionHotKey, id: 2) { [weak self] in
                Task { @MainActor in
                    self?.presentSelectionFromHotKey()
                }
            } ?? noErr
            if status == noErr {
                registeredSelectionHotKey = selectionHotKey
            } else if let registeredSelectionHotKey {
                AppSettings.saveSelectionHotKey(registeredSelectionHotKey)
            }
        }
    }

    private func presentInputWorkflow() {
        if AppSettings.usesGrammarFixture {
            viewModel.presentGrammarFixture()
            let panel = ensurePanel()
            panel.setContentSize(contentSize)
            position(panel)
            show(panel)
            return
        }

        let setupGateStatus = AppSettings.setupGateStatus
        guard setupGateStatus.requiredAction == .useLingobar else {
            viewModel.presentSetupGate(setupGateStatus)
            let panel = ensurePanel()
            panel.setContentSize(contentSize)
            position(panel)
            show(panel)
            return
        }

        viewModel.presentInputMode(reusingVisibleSession: panel?.isVisible == true)
        let panel = ensurePanel()
        panel.setContentSize(contentSize)
        position(panel)
        show(panel)
    }

    private func presentSelectionWorkflow(captureSelectionByCopying: Bool) {
        if AppSettings.usesGrammarFixture {
            viewModel.presentGrammarFixture()
            let panel = ensurePanel()
            panel.setContentSize(contentSize)
            position(panel)
            show(panel)
            return
        }

        let setupGateStatus = AppSettings.setupGateStatus
        guard setupGateStatus.requiredAction == .useLingobar else {
            viewModel.presentSetupGate(setupGateStatus)
            let panel = ensurePanel()
            panel.setContentSize(contentSize)
            position(panel)
            show(panel)
            return
        }

        let sourceAppName = frontmostSourceAppName()
        let selection = captureSelectionByCopying
            ? selectionReader.selectedTextIncludingClipboardFallback()
            : selectionReader.selectedText()
        if let selection, !selection.isEmpty {
            viewModel.present(selection: selection, sourceAppName: sourceAppName)
        } else if captureSelectionByCopying {
            viewModel.presentRecentSelectionHistoryOrExample(sourceAppName: sourceAppName)
        } else {
            viewModel.presentInputMode()
        }
        let panel = ensurePanel()
        panel.setContentSize(contentSize)
        position(panel)
        show(panel)
    }

    private func startSelectionPolling() {
        stopSelectionMonitoring()
        selectionEventMonitor = NSEvent.addGlobalMonitorForEvents(
            matching: [.leftMouseDown, .leftMouseUp, .keyUp]
        ) { [weak self] event in
            Task { @MainActor in
                self?.handleSelectionEvent(event)
            }
        }
        let timer = Timer(timeInterval: Self.selectionPollInterval, repeats: true) { [weak self] _ in
            Task { @MainActor in
                self?.pollSelectionForLauncher()
            }
        }
        RunLoop.main.add(timer, forMode: .common)
        selectionPollTimer = timer
    }

    func handleSelectionEvent(_ event: NSEvent) {
        switch event.type {
        case .leftMouseDown:
            selectionPresentationGate.interactionBegan(at: event.locationInWindow)
            hideSelectionLauncher()
        case .leftMouseUp:
            selectionPresentationGate.interactionEnded(
                at: ProcessInfo.processInfo.systemUptime,
                location: event.locationInWindow,
                clickCount: event.clickCount
            )
        case .keyUp:
            pollSelectionForLauncher()
        default:
            break
        }
    }

    private func stopSelectionMonitoring() {
        selectionPollTimer?.invalidate()
        selectionPollTimer = nil
        if let selectionEventMonitor {
            NSEvent.removeMonitor(selectionEventMonitor)
            self.selectionEventMonitor = nil
        }
    }

    private func pollSelectionForLauncher() {
        if panel?.isVisible == true, viewModel.keepsCurrentSessionOnSelectionChange {
            return
        }
        guard AppSettings.triggerOnSelection,
              AppSettings.showSelectionFloatButton,
              AppSettings.setupGateStatus.requiredAction == .useLingobar else {
            hideSelectionLauncher()
            selectionPresentationGate.clearPresentedSelection()
            return
        }
        guard !isLingoPeekFrontmost else {
            return
        }
        guard selectionPresentationGate.canPresent(
            at: ProcessInfo.processInfo.systemUptime,
            primaryMouseButtonPressed: NSEvent.pressedMouseButtons & 1 != 0
        ) else {
            return
        }
        guard let selection = selectionReader.selectedText(),
              !selection.isEmpty else {
            handleMissingSelection()
            return
        }

        emptySelectionPollCount = 0
        guard selectionPresentationGate.shouldPresentSelection(selection) else {
            return
        }
        presentLauncher(selection: selection, sourceAppName: frontmostSourceAppName())
    }

    private func handleMissingSelection() {
        guard viewModel.mode == .launcher else {
            emptySelectionPollCount = 0
            return
        }
        emptySelectionPollCount += 1
        if emptySelectionPollCount >= 2 {
            hideSelectionLauncher()
        }
    }

    private func hideSelectionLauncher() {
        if viewModel.mode == .launcher {
            panel?.orderOut(nil)
        }
        emptySelectionPollCount = 0
    }

    #endif
    private var isLingoPeekFrontmost: Bool {
        NSWorkspace.shared.frontmostApplication?.processIdentifier == ProcessInfo.processInfo.processIdentifier
    }

    private func presentLauncher(selection: String, sourceAppName: String) {
        selectionPresentationGate.recordPresentedSelection(selection)
        viewModel.presentSelectionLauncher(selection: selection, sourceAppName: sourceAppName)
        let panel = ensurePanel()
        panel.setContentSize(contentSize)
        positionLauncher(panel)
        showLauncher(panel)
    }

    private func show(_ panel: NSPanel) {
        rememberFocusReturnApplication(NSWorkspace.shared.frontmostApplication)
        NSRunningApplication.current.activate(options: [.activateAllWindows])
        NSApp.activate(ignoringOtherApps: true)
        panel.makeKeyAndOrderFront(nil)
        panel.makeMain()
    }

    private func rememberFocusReturnApplication(_ application: NSRunningApplication?) {
        guard application?.processIdentifier != ProcessInfo.processInfo.processIdentifier else { return }
        focusReturnWindow = nil
        focusReturnApplication = application?.activationPolicy == .regular ? application : nil
    }

    private func returnFocusFromPinnedPanel() {
        guard NSApp.isActive, isLingoPeekFrontmost, panel?.isKeyWindow == true else { return }
        if let window = focusReturnWindow, window.isVisible, !window.isMiniaturized {
            window.makeKeyAndOrderFront(nil)
            return
        }
        if let application = focusReturnApplication, !application.isTerminated, !application.isHidden {
            NSApp.yieldActivation(to: application)
            if application.activate(from: .current, options: []) { return }
        }
        NSApp.deactivate()
    }

    private func showLauncher(_ panel: NSPanel) {
        panel.orderFrontRegardless()
    }

    func hide() {
        viewModel.cancelPendingRequests()
        panel?.orderOut(nil)
    }

    private func installStatusItem() {
        guard statusItem == nil else {
            return
        }
        let item = NSStatusBar.system.statusItem(withLength: NSStatusItem.variableLength)
        item.button?.title = "L"
        item.button?.toolTip = "Lingobar"

        let menu = NSMenu()
        menu.addItem(NSMenuItem(title: "Show Lingobar", action: #selector(showFromMenu), keyEquivalent: "l"))
        menu.addItem(NSMenuItem(title: "Hide", action: #selector(hideFromMenu), keyEquivalent: "w"))
        menu.addItem(.separator())
        menu.addItem(NSMenuItem(title: "Open Lingobar Hub", action: #selector(showHubFromMenu), keyEquivalent: "h"))
        menu.addItem(NSMenuItem(title: "Settings...", action: #selector(showSettingsFromMenu), keyEquivalent: ","))
        if let checkForUpdatesItem = appUpdater?.makeCheckForUpdatesMenuItem() {
            menu.addItem(checkForUpdatesItem)
        }
        menu.addItem(.separator())
        menu.addItem(NSMenuItem(title: "Quit LingoPeek", action: #selector(quitFromMenu), keyEquivalent: "q"))
        menu.items
            .filter { $0.action != nil && $0.target == nil }
            .forEach { $0.target = self }
        item.menu = menu
        statusItem = item
    }

    private func removeStatusItem() {
        guard let statusItem else {
            return
        }
        NSStatusBar.system.removeStatusItem(statusItem)
        self.statusItem = nil
    }

    private func updateStatusItemVisibility() {
        if !AppDistribution.isStore && AppSettings.showMenuBarIcon {
            installStatusItem()
        } else {
            removeStatusItem()
        }
    }

    private func ensurePanel() -> NSPanel {
        if let panel {
            return panel
        }

        let panel = LingobarPanel(
            contentRect: NSRect(origin: .zero, size: Self.selectionPanelSize),
            styleMask: [.borderless],
            backing: .buffered,
            defer: false
        )
        panel.onCancel = { [weak self] in
            guard let self else { return }
            if viewModel.isPinned {
                returnFocusFromPinnedPanel()
            } else {
                hide()
            }
        }
        panel.onLanguageAction = { [weak self] descriptor in
            self?.viewModel.perform(descriptor)
        }
        panel.isReleasedWhenClosed = false
        panel.level = .floating
        panel.backgroundColor = .clear
        panel.isOpaque = false
        panel.hasShadow = false
        panel.becomesKeyOnlyIfNeeded = false
        panel.hidesOnDeactivate = false
        panel.isMovableByWindowBackground = false
        panel.collectionBehavior = [.moveToActiveSpace, .fullScreenAuxiliary, .transient]
        panel.title = AppDistribution.isStore ? "LingoPeek" : "Lingobar"
        panel.delegate = self
        panel.contentView = NSHostingView(
            rootView: LingobarRootView(
                viewModel: viewModel,
                onClose: { [weak self] in
                    self?.hide()
                },
                onOpenSettings: { [weak self] in
                    guard let self else { return }
                    if viewModel.mode == .setup {
                        hide()
                        hubWindowController.show(section: .settings, settingsSection: .ai)
                    } else {
                        hubWindowController.show(section: .settings)
                    }
                },
                onOpenAISettings: { [weak self] in
                    self?.hide()
                    self?.showAISettings()
                },
                onOpenAccessibility: { [weak self] in
                    guard !AppSettings.usesIsolatedUITestData else { return }
                    Self.openAccessibilitySettings()
                    self?.refreshRuntimeSettings()
                },
                onOpenCollection: { [weak self] collectedPhraseID in
                    self?.hide()
                    self?.hubWindowController.show(section: .collection, selectedCollectionID: collectedPhraseID)
                },
                onOpenCorpus: { [weak self] id in
                    self?.hide()
                    self?.hubWindowController.show(section: .corpus, selectedCorpusID: id)
                },
                onSelectionBodyHeight: { [weak self] height in
                    // Size to the measured content on the next turn, outside SwiftUI layout.
                    DispatchQueue.main.async { [weak self] in
                        guard let self, self.viewModel.mode == .selection, self.viewModel.canUseResult,
                              self.viewModel.grammarResult == nil, height.isFinite, height > 0 else { return }
                        let measured = min(300, max(130, ceil(height)))
                        guard self.selectionBodyHeight != measured else { return }
                        self.selectionBodyHeight = measured
                        self.resizePanelForCurrentState()
                    }
                }
            )
        )
        panel.orderFrontRegardless()
        self.panel = panel
        return panel
    }

    private var contentSize: NSSize {
        let baseSize = switch viewModel.mode {
        case .setup:
            NSSize(width: 720, height: LingobarRootView.setupHeight)
        case .launcher:
            NSSize(width: 216, height: 46)
        case .selection:
            if viewModel.usesCompactRecoveryPanel {
                NSSize(width: 720, height: LingobarRootView.recoveryHeight)
            } else if viewModel.action.builtInAction == .grammar, viewModel.grammarResult != nil {
                Self.grammarPanelSize
            } else if viewModel.isLoading {
                Self.selectionLoadingPanelSize
            } else {
                NSSize(width: Self.selectionPanelSize.width, height: Self.selectionPanelSize.height - 300 + selectionBodyHeight)
            }
        case .input:
            if viewModel.usesCompactRecoveryPanel {
                NSSize(width: 720, height: LingobarRootView.recoveryHeight)
            } else if viewModel.isLoading {
                Self.inputLoadingPanelSize
            } else {
                viewModel.showsResult ? Self.inputResultPanelSize : Self.inputEmptyPanelSize
            }
        }
        let screen = placementVisibleFrame(for: panel?.frame.origin ?? savedPanelOrigin() ?? NSEvent.mouseLocation)
        let width = viewModel.isFollowUpOpen
            ? min(baseSize.width + Self.followUpGap + Self.followUpPaneWidth, max(baseSize.width, screen.width - 48))
            : baseSize.width
        let preferredHeight = viewModel.isFollowUpOpen ? max(baseSize.height, Self.followUpMinimumHeight) : baseSize.height
        return NSSize(width: width, height: min(preferredHeight, max(1, screen.height - 48)))
    }

    private func resizePanelForCurrentState() {
        guard let panel else {
            return
        }
        let top = panel.frame.maxY
        updatePanelProgrammatically {
            panel.setContentSize(contentSize)
        }
        let anchored = NSPoint(x: panel.frame.minX, y: top - panel.frame.height)
        let origin = clampedOrigin(anchored, size: panel.frame.size, in: placementVisibleFrame(for: anchored))
        if origin != panel.frame.origin {
            updatePanelProgrammatically {
                panel.setFrameOrigin(origin)
            }
        }
        if savedPanelOrigin() != nil {
            savePanelPosition(panel.frame.origin)
        }
    }

    private func frontmostSourceAppName() -> String {
        let appName = NSWorkspace.shared.frontmostApplication?.localizedName
        guard let appName, appName != "LingoPeek" else {
            return "当前 App"
        }
        return appName
    }

    private func position(_ panel: NSPanel) {
        let visibleFrame = placementVisibleFrame(for: savedPanelOrigin() ?? NSEvent.mouseLocation)
        let origin = savedPanelOrigin()
            ?? centeredOrigin(size: panel.frame.size, in: visibleFrame)
        updatePanelProgrammatically {
            panel.setFrameOrigin(clampedOrigin(origin, size: panel.frame.size, in: visibleFrame))
        }
    }

    private func positionLauncher(_ panel: NSPanel) {
        let mouse = NSEvent.mouseLocation
        let visibleFrame = placementVisibleFrame(for: mouse)
        let origin = NSPoint(x: mouse.x + 12, y: mouse.y - panel.frame.height - 8)
        updatePanelProgrammatically {
            panel.setFrameOrigin(clampedOrigin(origin, size: panel.frame.size, in: visibleFrame))
        }
    }

    private func savedPanelOrigin() -> NSPoint? {
        guard panelDefaults.object(forKey: Self.savedPanelOriginXKey) != nil,
              panelDefaults.object(forKey: Self.savedPanelOriginYKey) != nil else {
            return nil
        }
        return NSPoint(
            x: panelDefaults.double(forKey: Self.savedPanelOriginXKey),
            y: panelDefaults.double(forKey: Self.savedPanelOriginYKey)
        )
    }

    private func savePanelPosition(_ origin: NSPoint) {
        panelDefaults.set(origin.x, forKey: Self.savedPanelOriginXKey)
        panelDefaults.set(origin.y, forKey: Self.savedPanelOriginYKey)
    }

    private func updatePanelProgrammatically(_ updates: () -> Void) {
        isPositioningProgrammatically = true
        updates()
        isPositioningProgrammatically = false
    }

    private func centeredOrigin(size: NSSize, in visibleFrame: NSRect) -> NSPoint {
        NSPoint(
            x: visibleFrame.midX - size.width / 2,
            y: visibleFrame.midY - size.height / 2
        )
    }

    private func clampedOrigin(_ origin: NSPoint, size: NSSize, in visibleFrame: NSRect) -> NSPoint {
        let margin: CGFloat = 24
        let minX = visibleFrame.minX + margin
        let maxX = visibleFrame.maxX - size.width - margin
        let minY = visibleFrame.minY + margin
        let maxY = visibleFrame.maxY - size.height - margin
        return NSPoint(
            x: min(max(origin.x, minX), max(minX, maxX)),
            y: min(max(origin.y, minY), max(minY, maxY))
        )
    }

    private func placementVisibleFrame(for point: NSPoint) -> NSRect {
        NSScreen.screens.first { screen in
            screen.frame.contains(point) || screen.visibleFrame.contains(point)
        }?.visibleFrame
            ?? NSScreen.main?.visibleFrame
            ?? NSScreen.screens.first?.visibleFrame
            ?? NSRect(x: 0, y: 0, width: 1280, height: 800)
    }

    func windowDidMove(_ notification: Notification) {
        guard let panel = notification.object as? NSPanel, panel === self.panel else {
            return
        }
        guard !isPositioningProgrammatically else {
            return
        }
        savePanelPosition(panel.frame.origin)
    }

    func windowDidResignKey(_ notification: Notification) {
        guard let panel, notification.object as? NSPanel === panel,
              viewModel.mode == .input, viewModel.inputText.isEmpty,
              !viewModel.showsResult, !viewModel.isLoading,
              !viewModel.isPinned, !viewModel.isFollowUpOpen else {
            return
        }
        hide()
    }

    @objc private func showFromMenu() {
        present()
    }

    @objc private func hideFromMenu() {
        hide()
    }

    @objc private func showSettingsFromMenu() {
        hubWindowController.show(section: .settings)
    }

    @objc private func showHubFromMenu() {
        showHub()
    }

    func showHubSettings() {
        hubWindowController.show(section: .settings)
    }

    @discardableResult
    func showNewExpression(_ selection: String = "") -> Bool {
        hubWindowController.newExpression(selection)
    }

    func showAISettings() {
        hubWindowController.show(section: .settings, settingsSection: .ai)
    }

    func showHub() {
        hubWindowController.show(section: .home)
    }

    @objc private func quitFromMenu() {
        NSApp.terminate(nil)
    }

    #if !LINGOPEEK_APP_STORE
    private static func openAccessibilitySettings() {
        if let url = URL(string: "x-apple.systempreferences:com.apple.preference.security?Privacy_Accessibility") {
            NSWorkspace.shared.open(url)
        }
    }

    #else
    private static func openAccessibilitySettings() {}
    #endif
    private func presentStudyText(_ text: String, action: LanguageAction) {
        guard AppSettings.aiConfiguration.isUsable else {
            showAISettings()
            return
        }
        focusReturnWindow = NSApp.keyWindow
        focusReturnApplication = nil
        hide()
        viewModel.present(
            selection: text, sourceAppName: "手动输入", requestedActionID: action.actionID,
            recordsLearningEncounter: action == .translate, prefillsClipboard: false
        )
        let panel = ensurePanel()
        panel.setContentSize(contentSize)
        position(panel)
        show(panel)
    }

    private func presentFromHub(_ item: LingobarHubLibraryItem) {
        let selectedText = [
            item.sourceText,
            item.copyText,
            item.visibleText,
            item.title
        ]
            .map { $0.trimmingCharacters(in: .whitespacesAndNewlines) }
            .first { !$0.isEmpty } ?? ""
        guard !selectedText.isEmpty else {
            return
        }
        focusReturnWindow = NSApp.keyWindow
        focusReturnApplication = nil
        hide()
        switch LingobarRelaunchPlanner.plan(
            snapshots: item.resultSnapshots,
            sourceAction: item.action,
            sourceActionID: item.actionID,
            requestedAction: nil
        ) {
        case .openSnapshot(let snapshot):
            viewModel.presentSnapshot(
                sourceText: selectedText,
                sourceAppName: item.source,
                sourceAction: item.action,
                sourceActionID: item.actionID,
                sourceActionTitle: item.actionTitle,
                resultSnapshot: snapshot.result,
                grammarSnapshot: snapshot.grammarResult,
                resultSnapshots: item.resultSnapshots
            )
        case .requestLLM:
            // Items without a snapshot must never send text just because they were opened.
            _ = hubWindowController.newExpression(selectedText)
            return
        }
        let panel = ensurePanel()
        panel.setContentSize(contentSize)
        position(panel)
        show(panel)
    }
}

private final class LingobarPanel: NSPanel {
    var onCancel: (() -> Void)?
    var onLanguageAction: ((LingobarActionDescriptor) -> Void)?

    override var canBecomeKey: Bool {
        true
    }

    override var canBecomeMain: Bool {
        true
    }

    override func sendEvent(_ event: NSEvent) {
        if event.type == .keyDown, event.keyCode == UInt16(kVK_Escape) {
            if let input = firstResponder as? NSTextView, input.hasMarkedText() {
                input.inputContext?.discardMarkedText()
                if input.hasMarkedText() {
                    input.insertText("", replacementRange: input.markedRange())
                }
                return
            }
            onCancel?()
            return
        }
        if event.type == .keyDown, handleLingobarShortcut(event) {
            return
        }
        super.sendEvent(event)
    }

    override func performKeyEquivalent(with event: NSEvent) -> Bool {
        handleLingobarShortcut(event) || super.performKeyEquivalent(with: event)
    }

    override func cancelOperation(_ sender: Any?) {
        if let input = firstResponder as? NSTextView, input.hasMarkedText() { return }
        onCancel?()
    }

    private func handleLingobarShortcut(_ event: NSEvent) -> Bool {
        guard event.type == .keyDown,
              let keyEquivalent = event.charactersIgnoringModifiers,
              let descriptor = LingobarActionCatalog.matchingKeyboardShortcut(
                keyEquivalent: keyEquivalent,
                command: event.modifierFlags.contains(.command),
                option: event.modifierFlags.contains(.option),
                control: event.modifierFlags.contains(.control),
                shift: event.modifierFlags.contains(.shift),
                descriptors: AppSettings.actionDescriptors
              ) else {
            return false
        }

        onLanguageAction?(descriptor)
        return true
    }
}
