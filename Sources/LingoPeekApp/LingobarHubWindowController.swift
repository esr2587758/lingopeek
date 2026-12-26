import AppKit
import Carbon.HIToolbox
import LingobarCore
import SwiftUI

@MainActor
final class LingobarHubWindowController {
    private let state: LingobarHubState
    private var window: LingobarHubWindow?
    private let onRelaunch: (LingobarHubLibraryItem) -> Void
    private let onPreviewSelection: ((String) -> Void)?

    init(
        learning: LearningSharedData,
        onRelaunch: @escaping (LingobarHubLibraryItem) -> Void,
        onDeleteLearningContent: @escaping (String?) -> Void,
        onPreviewSelection: ((String) -> Void)? = nil
    ) {
        state = LingobarHubState(learning: learning)
        state.onDeleteLearningContent = onDeleteLearningContent
        self.onRelaunch = onRelaunch
        self.onPreviewSelection = onPreviewSelection
    }

    func show(
        section: LingobarHubSection = .home,
        selectedCollectionID: UUID? = nil,
        selectedHistoryID: UUID? = nil,
        selectedCorpusID: UUID? = nil
    ) {
        state.selectedSection = section
        if let selectedCollectionID {
            state.collectionQuery = ""
            state.collectionFilter = .all
            state.selectedCollectionID = selectedCollectionID
        }
        state.selectedHistoryID = selectedHistoryID
        state.selectedCorpusID = selectedCorpusID
        state.refresh()
        let window = ensureWindow()
        NSApp.activate(ignoringOtherApps: true)
        window.makeKeyAndOrderFront(nil)
        window.makeMain()
    }

    func close() {
        window?.orderOut(nil)
    }

    private func ensureWindow() -> LingobarHubWindow {
        if let window {
            return window
        }

        let screenSize = NSScreen.main?.visibleFrame.size ?? LingobarHubWindow.hubSize
        let initialSize = NSSize(
            width: min(screenSize.width, LingobarHubWindow.hubSize.width),
            height: min(screenSize.height, LingobarHubWindow.hubSize.height)
        )
        let window = LingobarHubWindow(
            contentRect: NSRect(origin: .zero, size: initialSize),
            styleMask: [.borderless, .resizable],
            backing: .buffered,
            defer: false
        )
        window.contentMinSize = NSSize(
            width: min(initialSize.width, 760),
            height: min(initialSize.height, 570)
        )
        window.isReleasedWhenClosed = false
        window.backgroundColor = .clear
        window.isOpaque = false
        window.hasShadow = true
        window.isMovableByWindowBackground = true
        window.title = "Lingobar Hub"
        window.collectionBehavior = [.canJoinAllSpaces, .fullScreenAuxiliary]
        window.onCancel = { [weak self] in
            self?.close()
        }
        window.contentView = NSHostingView(
            rootView: LingobarHubView(
                state: state,
                onClose: { [weak self] in
                    self?.close()
                },
                onOpenAccessibility: { [weak self] in
                    guard !AppSettings.usesIsolatedUITestData else { return }
                    Self.openAccessibilitySettings()
                    self?.state.refreshSettings()
                },
                onRelaunch: { [weak self] item in
                    self?.onRelaunch(item)
                },
                onPreviewSelection: onPreviewSelection
            )
        )
        window.center()
        self.window = window
        return window
    }

    private static func openAccessibilitySettings() {
        if let url = URL(string: "x-apple.systempreferences:com.apple.preference.security?Privacy_Accessibility") {
            NSWorkspace.shared.open(url)
        }
    }
}

private final class LingobarHubWindow: NSWindow {
    static let hubSize = NSSize(width: 920, height: 624)

    var onCancel: (() -> Void)?

    override var canBecomeKey: Bool {
        true
    }

    override var canBecomeMain: Bool {
        true
    }

    override func sendEvent(_ event: NSEvent) {
        if event.type == .keyDown, event.keyCode == UInt16(kVK_Escape) {
            onCancel?()
            return
        }
        super.sendEvent(event)
    }

    override func performKeyEquivalent(with event: NSEvent) -> Bool {
        if event.type == .keyDown,
           event.modifierFlags.contains(.command),
           event.charactersIgnoringModifiers?.lowercased() == "w" {
            onCancel?()
            return true
        }
        return super.performKeyEquivalent(with: event)
    }
}
