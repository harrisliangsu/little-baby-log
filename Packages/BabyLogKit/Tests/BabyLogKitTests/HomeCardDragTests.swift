import Testing
@testable import BabyLogKit

struct HomeCardDragTests {
    @Test func crossingASlotEjectsItsSiblingBeforeRelease() throws {
        let original = BabyHomeLayout(cards: [.breast, .formula, .wet, .sleep], detailCards: [.formula])
        var drag = try #require(HomeCardDrag(
            source: .formula, order: original.recordCards,
            midpoints: [.breast: 60, .formula: 130, .wet: 210, .sleep: 295], startingY: 135
        ))
        #expect(!drag.update(to: 150))
        #expect(drag.order == original.recordCards)
        #expect(drag.update(to: 208))
        #expect(drag.order == [.breast, .wet, .formula, .sleep])
        #expect(drag.update(to: 310))
        #expect(drag.order == [.breast, .wet, .sleep, .formula])
        #expect(!drag.update(to: 306))
        #expect(drag.update(to: 240))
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
        #expect(drag.update(to: 130))
        #expect(drag.order == [.breast, .formula, .sleep, .wet])
        #expect(drag.update(to: 75))
        #expect(drag.order == [.breast, .sleep, .formula, .wet])
        #expect(!drag.update(to: 10)) // The offscreen breast row cannot win.
        #expect(drag.update(to: 264))
        #expect(drag.destination == nil)
        #expect(drag.order == drag.originalOrder)
    }
}
