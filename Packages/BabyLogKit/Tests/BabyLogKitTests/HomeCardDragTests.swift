import Testing
@testable import BabyLogKit

struct HomeCardDragTests {
    @Test func crossingASlotEjectsItsSiblingBeforeRelease() throws {
        let original = BabyHomeLayout(cards: [.breast, .formula, .wet, .sleep], detailCards: [.formula])
        var drag = try #require(HomeCardDrag(
            source: .formula, order: original.recordCards,
            midpoints: [.breast: 60, .formula: 130, .wet: 210, .sleep: 295], startingY: 135
        ))
        let moved1 = drag.update(to: 150)
        #expect(!moved1)
        #expect(drag.order == original.recordCards)
        let moved2 = drag.update(to: 208)
        #expect(moved2)
        #expect(drag.order == [.breast, .wet, .formula, .sleep])
        let moved3 = drag.update(to: 310)
        #expect(moved3)
        #expect(drag.order == [.breast, .wet, .sleep, .formula])
        let moved4 = drag.update(to: 306)
        #expect(!moved4)
        let moved5 = drag.update(to: 240)
        #expect(moved5)
        #expect(drag.order == [.breast, .wet, .formula, .sleep])
        // Persistence is separate; discarding this draft leaves the layout unchanged.
        #expect(original.cards == [.breast, .formula, .wet, .sleep])
        let committed = original.moving(drag.source, onto: try #require(drag.destination))
        #expect(committed.recordCards == drag.order)
        #expect(committed.detailCards == [.formula])
    }

    @Test func returningToTheOriginalSlotCancelsThePendingMove() throws {
        var drag = try #require(HomeCardDrag(
            source: .sleep, order: [.breast, .formula, .wet, .sleep],
            midpoints: [.formula: 94, .wet: 170, .sleep: 255], startingY: 264
        ))
        let moved6 = drag.update(to: 130)
        #expect(moved6)
        #expect(drag.order == [.breast, .formula, .sleep, .wet])
        let moved7 = drag.update(to: 75)
        #expect(moved7)
        #expect(drag.order == [.breast, .sleep, .formula, .wet])
        let moved8 = drag.update(to: 10)
        #expect(!moved8) // The offscreen breast row cannot win.
        let moved9 = drag.update(to: 264)
        #expect(moved9)
        #expect(drag.destination == nil)
        #expect(drag.order == drag.originalOrder)
    }
}
