import AppKit
import LingobarCore
import SwiftUI
import XCTest
@testable import LingoPeekApp

@MainActor
enum LearningSharedScreenshots {
    static var isEnabled: Bool {
        ProcessInfo.processInfo.environment["LINGOPEEK_LEARNING_SCREENSHOTS"]?.isEmpty == false
    }

    static func hub(_ name: String, state: LingobarHubState) throws {
        try capture(
            name,
            view: LingobarHubView(
                state: state, onClose: {}, onOpenAccessibility: {}, onRelaunch: { _ in }, onPreviewSelection: { _ in }
            ),
            size: NSSize(width: 920, height: 624)
        )
    }

    static func result(_ name: String, model: LingobarViewModel) throws {
        try capture(name, view: LingobarRootView(viewModel: model), size: NSSize(width: 720, height: 492))
    }

    static func clickHub(
        _ point: CGPoint,
        state: LingobarHubState,
        onRelaunch: @escaping (LingobarHubLibraryItem) -> Void = { _ in }
    ) throws {
        try click(
            point,
            view: LingobarHubView(
                state: state, onClose: {}, onOpenAccessibility: {}, onRelaunch: onRelaunch, onPreviewSelection: { _ in }
            ),
            size: NSSize(width: 920, height: 624)
        )
    }

    static let revisitHistoryPoint = CGPoint(x: 486, y: 429)

    static func clickResult(_ point: CGPoint, model: LingobarViewModel, onOpenCorpus: @escaping (UUID) -> Void) throws {
        try click(
            point,
            view: LingobarRootView(viewModel: model, onOpenCorpus: onOpenCorpus),
            size: NSSize(width: 720, height: 492)
        )
    }

    private static func click(_ point: CGPoint, view: some View, size: NSSize) throws {
        let (window, _) = hosted(view: view, size: size)
        defer { window.close() }
        window.setFrameOrigin(NSPoint(x: -2000, y: -2000))
        window.orderFrontRegardless()
        window.makeKey()
        RunLoop.current.run(until: Date().addingTimeInterval(0.05))
        try click(point, in: window)
    }

    static func click(_ point: CGPoint, in window: NSWindow) throws {
        let height = try XCTUnwrap(window.contentView?.bounds.height)
        let location = NSPoint(x: point.x, y: height - point.y)
        for type in [NSEvent.EventType.leftMouseDown, .leftMouseUp] {
            let event = try XCTUnwrap(NSEvent.mouseEvent(
                with: type, location: location, modifierFlags: [], timestamp: ProcessInfo.processInfo.systemUptime,
                windowNumber: window.windowNumber, context: nil, eventNumber: 0, clickCount: 1, pressure: 1
            ))
            NSApp.postEvent(event, atStart: false)
        }
        let deadline = Date().addingTimeInterval(0.1)
        while let event = NSApp.nextEvent(matching: [.leftMouseDown, .leftMouseUp], until: deadline, inMode: .default, dequeue: true) {
            if event.window === window { window.sendEvent(event) }
        }
        RunLoop.current.run(until: Date().addingTimeInterval(0.05))
    }

    private static func capture(_ name: String, view: some View, size: NSSize) throws {
        guard isEnabled else { return }
        let (window, host) = hosted(view: view, size: size)
        defer { window.close() }
        try capture(name, host: host)
    }

    static func capture(_ name: String, host: NSView) throws {
        guard let path = ProcessInfo.processInfo.environment["LINGOPEEK_LEARNING_SCREENSHOTS"], !path.isEmpty else { return }
        let output = URL(fileURLWithPath: path, isDirectory: true)
        try FileManager.default.createDirectory(at: output, withIntermediateDirectories: true)
        host.layoutSubtreeIfNeeded()
        let bounds = host.bounds
        let bitmap = try XCTUnwrap(host.bitmapImageRepForCachingDisplay(in: bounds))
        host.cacheDisplay(in: bounds, to: bitmap)
        let data = try XCTUnwrap(bitmap.representation(using: .png, properties: [:]))
        try data.write(to: output.appending(path: name), options: .atomic)
    }

    static func hosted<Content: View>(view: Content, size: NSSize) -> (NSWindow, NSView) {
        _ = NSApplication.shared
        let bounds = NSRect(origin: .zero, size: size)
        let host = NSHostingView(rootView: view.environment(\.colorScheme, .dark))
        let window = LearningSharedTestWindow(contentRect: bounds, styleMask: .borderless, backing: .buffered, defer: false)
        window.isReleasedWhenClosed = false
        window.backgroundColor = .clear
        window.isOpaque = false
        window.contentView = host
        host.frame = bounds
        window.layoutIfNeeded()
        host.layoutSubtreeIfNeeded()
        host.displayIfNeeded()
        return (window, host)
    }
}

private final class LearningSharedTestWindow: NSWindow {
    override var canBecomeKey: Bool { true }
    override var canBecomeMain: Bool { true }
}
