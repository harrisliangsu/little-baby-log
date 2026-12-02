import Foundation

/// The draft order for one long press. Positions are snapshotted at lift time:
/// reading moving cells' positions during the gesture would make them jump back.
public struct HomeCardDrag {
    public let source: HomeCard
    public let originalOrder: [HomeCard]
    private let originalMidpoints: [HomeCard: CGFloat]
    private let startingY: CGFloat
    private var target: HomeCard

    public init?(source: HomeCard, order: [HomeCard], midpoints: [HomeCard: CGFloat], startingY: CGFloat) {
        guard order.contains(source), midpoints[source] != nil else { return nil }
        self.source = source
        self.originalOrder = order
        self.originalMidpoints = midpoints
        self.startingY = startingY
        self.target = source
    }

    /// Opt in a small tolerance just before the frozen midpoint. It covers the
    /// display rounding of fractional-point frames without reacting to a tap.
    @discardableResult public mutating func update(to y: CGFloat) -> Bool {
        let oldTarget = target
        let sourceIndex = originalOrder.firstIndex(of: source)!
        target = source
        if y < startingY - 12 {
            for card in originalOrder.prefix(sourceIndex).reversed() {
                guard let midpoint = originalMidpoints[card] else { continue }
                if y <= midpoint + 4 { target = card }
            }
        } else if y > startingY + 12 {
            for card in originalOrder.dropFirst(sourceIndex + 1) {
                guard let midpoint = originalMidpoints[card] else { continue }
                if y >= midpoint - 4 { target = card }
            }
        }
        return target != oldTarget
    }

    public var destination: HomeCard? {
        source == target ? nil : target
    }

    public var order: [HomeCard] {
        BabyHomeLayout(cards: originalOrder).moving(source, onto: target).recordCards
    }
}
