import Foundation

public struct SelectionLauncherPresentationGate {
    private static let minimumDragDistance: CGFloat = 3
    private let settleInterval: TimeInterval
    private var mouseDownLocation: CGPoint?
    private var earliestPresentationTime: TimeInterval?
    private var presentedSelection: String?

    public init(settleInterval: TimeInterval) {
        self.settleInterval = settleInterval
    }

    public mutating func interactionBegan(at location: CGPoint = CGPoint(x: 0, y: 0)) {
        mouseDownLocation = location
        earliestPresentationTime = nil
    }

    public mutating func interactionEnded(
        at uptime: TimeInterval,
        location: CGPoint? = nil,
        clickCount: Int = 1
    ) {
        earliestPresentationTime = uptime + settleInterval
        guard let start = mouseDownLocation else { return }
        mouseDownLocation = nil

        // A click can dismiss the launcher without changing the source selection.
        // Allow a deliberate drag or multi-click to select the same text again.
        let end = location ?? start
        if clickCount > 1 || hypot(end.x - start.x, end.y - start.y) >= Self.minimumDragDistance {
            clearPresentedSelection()
        }
    }

    public func canPresent(
        at uptime: TimeInterval,
        primaryMouseButtonPressed: Bool
    ) -> Bool {
        guard mouseDownLocation == nil, !primaryMouseButtonPressed else {
            return false
        }
        guard let earliestPresentationTime else {
            return true
        }
        return uptime >= earliestPresentationTime
    }

    public func shouldPresentSelection(_ selection: String) -> Bool {
        presentedSelection != selection
    }

    public mutating func recordPresentedSelection(_ selection: String) {
        presentedSelection = selection
    }

    public mutating func clearPresentedSelection() {
        presentedSelection = nil
    }
}
