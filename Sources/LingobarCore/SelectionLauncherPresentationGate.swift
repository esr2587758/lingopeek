import Foundation

public struct SelectionLauncherPresentationGate {
    private let settleInterval: TimeInterval
    private var interactionInProgress = false
    private var earliestPresentationTime: TimeInterval?

    public init(settleInterval: TimeInterval) {
        self.settleInterval = settleInterval
    }

    public mutating func interactionBegan() {
        interactionInProgress = true
        earliestPresentationTime = nil
    }

    public mutating func interactionEnded(at uptime: TimeInterval) {
        interactionInProgress = false
        earliestPresentationTime = uptime + settleInterval
    }

    public func canPresent(
        at uptime: TimeInterval,
        primaryMouseButtonPressed: Bool
    ) -> Bool {
        guard !interactionInProgress, !primaryMouseButtonPressed else {
            return false
        }
        guard let earliestPresentationTime else {
            return true
        }
        return uptime >= earliestPresentationTime
    }
}
