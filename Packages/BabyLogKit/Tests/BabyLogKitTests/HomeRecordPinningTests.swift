import Foundation
import Testing
@testable import BabyLogKit

struct HomeRecordPinningTests {
    @Test func existingLayoutKeepsItsOrderAndAllNewCardsStartInCatalogue() throws {
        let old = #"{"preference":"mixed","cards":["sleep","formula","wet"],"detailCards":["formula"]}"#
        let loaded = try JSONDecoder().decode(BabyHomeLayout.self, from: Data(old.utf8))
        #expect(loaded.recordCards == [.sleep, .formula, .wet])
        #expect(loaded.detailCards == [.formula])
        #expect(Set(loaded.otherCards).union(loaded.recordCards) == Set(HomeCard.allCases))
        #expect(Set(loaded.otherCards).isDisjoint(with: loaded.recordCards))
        #expect(BabyHomeLayout().recordCards == HomeCard.defaultOrder)
        let coreOnly = BabyHomeLayout().recordCards.allSatisfy { $0.isCore }
        #expect(coreOnly)
    }

    @Test func everyRecordKindCanBePinnedAndStartsTheMatchingEditor() throws {
        #expect(Set(HomeCard.allCases.map(\.eventKind)) == Set(EventKind.allCases))
        let babyID = UUID()
        let otherBabyID = UUID()
        let extras = HomeCard.allCases.filter { !$0.isCore }
        var layout = BabyHomeLayout()
        for card in extras {
            layout = layout.setting(card, visible: true)
            #expect(layout.recordCards.last == card)
            #expect(!layout.otherCards.contains(card))
            #expect(EventDraft(card: card).kind == card.eventKind)
            #expect(!Copy.card(card, .zh).isEmpty)
            #expect(!Copy.card(card, .en).isEmpty)
        }
        let data = HomeLayoutStore.save(layout, babyID: babyID, into: nil)
        let saved = HomeLayoutStore.load(babyID: babyID, from: data)
        #expect(saved.recordCards == HomeCard.defaultOrder + extras)
        #expect(saved.otherCards.isEmpty)
        #expect(HomeLayoutStore.load(babyID: otherBabyID, from: data).recordCards == HomeCard.defaultOrder)
        let unpinned = saved.setting(.temperature, visible: false)
        #expect(unpinned.otherCards == [.temperature])
        #expect(!unpinned.recordCards.contains(.temperature))
        #expect(EventDraft(card: .breastBottle).bottleContent == .breastMilk)
    }

    @MainActor
    @Test func pinnedRecordRoutesMatchItsHistoryWithoutChangingWidgetRows() {
        let (_, context) = TestSupport.makeContext()
        let baby = Baby.create(name: "Pin test", birthDate: .now, in: context)
        let expressed = LogEvent.create(kind: .bottle, for: baby, in: context)
        expressed.bottleContent = .breastMilk
        let formula = LogEvent.create(kind: .bottle, for: baby, in: context)
        formula.bottleContent = .formula
        let water = LogEvent.create(kind: .water, for: baby, in: context)
        let temperature = LogEvent.create(kind: .temperature, for: baby, in: context)
        let diaper = LogEvent.create(kind: .diaper, for: baby, in: context)
        diaper.diaperKind = .mixed

        #expect(HomeCardMatch.matches(expressed, card: .breastBottle))
        #expect(!HomeCardMatch.matches(formula, card: .breastBottle))
        #expect(!HomeCardMatch.matches(expressed, card: .formula))
        #expect(HomeCardMatch.matches(water, card: .water))
        #expect(!HomeCardMatch.matches(temperature, card: .water))
        #expect(HomeCardMatch.matches(diaper, card: .wet))
        #expect(HomeCardMatch.matches(diaper, card: .dirty))
        let events = [expressed, formula, water, temperature, diaper]
        #expect(HomeCardMatch.recordedCards(in: events) == [.breastBottle, .formula, .water, .temperature, .wet, .dirty])
        #expect(RecentCare.rows(from: events, now: .now).map(\.card) == [.formula, .wet])
    }
}
