import CoreData
import Foundation
import Testing
@testable import BabyLogKit

@MainActor
struct RecordDefaultTests {
    private func bottle(_ context: NSManagedObjectContext, _ baby: Baby, ml: Double, content: BottleContent?, at: Date) -> LogEvent {
        let event = LogEvent.create(kind: .bottle, for: baby, start: at, in: context)
        event.amountML = ml
        event.bottleContent = content
        return event
    }


    @Test func formulaUsesTheLatestCredibleEntryAndRoundsToTheNearestThirty() {
        let (_, context) = TestSupport.makeContext()
        let now = Date(timeIntervalSince1970: 1_700_000_000)
        let baby = Baby.create(name: "Ada", birthDate: now, in: context)
        let other = Baby.create(name: "Bo", birthDate: now, in: context)
        let events = [
            bottle(context, baby, ml: 200, content: .formula, at: now.addingTimeInterval(-300)),
            bottle(context, baby, ml: 134, content: nil, at: now.addingTimeInterval(-200)),
            bottle(context, baby, ml: 11, content: .formula, at: now.addingTimeInterval(-100)),
            bottle(context, other, ml: 190, content: .formula, at: now),
            bottle(context, baby, ml: 80, content: .breastMilk, at: now),
            bottle(context, baby, ml: 210, content: .formula, at: now.addingTimeInterval(60))
        ]
        let unknown = bottle(context, baby, ml: 270, content: nil, at: now)
        unknown.bottleContentRaw = "future-type"
        let draft = RecordDefaults.newDraft(kind: .bottle, events: events + [unknown], now: now, formulaBaby: baby)
        #expect(draft.amountML == 120)
        #expect(draft.startDate == now)
        #expect(draft.notes.isEmpty)
        let later = bottle(context, baby, ml: 135, content: .formula, at: now)
        #expect(RecordDefaults.formulaStartML(events: events + [later], baby: baby, now: now) == 150)
        #expect(events[1].bottleContentRaw == nil)
        #expect(events[2].amountML == 11)
    }

    @Test func missingOrInvalidHistoryStartsAtSixtyWithFourSteps() {
        let (_, context) = TestSupport.makeContext()
        let now = Date(timeIntervalSince1970: 1_700_000_000)
        let baby = Baby.create(name: "Ada", birthDate: now, in: context)
        let events = [11.0, 700.0].map { bottle(context, baby, ml: $0, content: .formula, at: now) }
        let start = RecordDefaults.formulaStartML(events: events, baby: baby, now: now)
        let fallback: [Double] = [60, 90, 120, 150]
        let hasHistory: [Double] = [150, 180, 210, 240]
        #expect(start == 60)
        #expect(RecordDefaults.formulaAmountShortcuts(startingAt: start) == fallback)
        #expect(RecordDefaults.formulaAmountShortcuts(startingAt: 150) == hasHistory)
    }

    @Test func medicineKeepsTheNameAndDropsTheDose() throws {
        let (_, context) = TestSupport.makeContext()
        let baby = Baby.create(name: "Ada", birthDate: .now, in: context)
        let event = LogEvent.create(kind: .medicine, for: baby, start: .now, in: context)
        event.medicineName = "维生素"
        event.dose = "1 ml"
        let events = try context.fetch(LogEvent.fetchRequest())
        let draft = RecordDefaults.newDraft(kind: .medicine, events: events, now: .now)
        #expect(draft.medicineName == "维生素")
        #expect(draft.dose.isEmpty)
    }

    @Test func growthAndSleepDoNotCopyTheLastMeasurement() throws {
        let (_, context) = TestSupport.makeContext()
        let baby = Baby.create(name: "Ada", birthDate: .now, in: context)
        let growth = LogEvent.create(kind: .growth, for: baby, start: .now, in: context)
        growth.weightKg = 8
        growth.lengthCm = 70
        let sleep = LogEvent.create(kind: .sleep, for: baby, start: Date().addingTimeInterval(-8 * 3600), in: context)
        sleep.endDate = Date().addingTimeInterval(-6 * 3600)
        let events = try context.fetch(LogEvent.fetchRequest())
        let nextGrowth = RecordDefaults.newDraft(kind: .growth, events: events, now: .now)
        #expect(nextGrowth.weightKg == 0)
        #expect(nextGrowth.lengthCm == 0)
        let nextSleep = RecordDefaults.newDraft(kind: .sleep, events: events, now: Date(timeIntervalSince1970: 1_800_000_000))
        #expect(nextSleep.endDate == Date(timeIntervalSince1970: 1_800_000_000))
        #expect(nextSleep.startDate == Date(timeIntervalSince1970: 1_800_000_000 - 3600))
    }
}
