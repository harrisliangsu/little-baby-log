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

    @Test func formulaUsesRecentIntakeAverageForOneBabyAndRoundsUp() throws {
        let (_, context) = TestSupport.makeContext()
        let now = Date(timeIntervalSince1970: 1_700_000_000)
        let baby = Baby.create(name: "Ada", birthDate: now, in: context)
        let other = Baby.create(name: "Bo", birthDate: now, in: context)
        for (offset, amount) in [11.0, 129, 114, 120].enumerated() {
            _ = bottle(context, baby, ml: amount, content: .formula, at: now.addingTimeInterval(Double(-(offset + 1) * 3600)))
        }
        _ = bottle(context, baby, ml: 129, content: .formula, at: now.addingTimeInterval(-7_200)) // duplicate
        _ = bottle(context, baby, ml: 180, content: .breastMilk, at: now.addingTimeInterval(-60))
        _ = bottle(context, other, ml: 200, content: .formula, at: now.addingTimeInterval(-90))
        _ = bottle(context, baby, ml: 180, content: .formula, at: now.addingTimeInterval(-20 * 86_400))
        let events = try context.fetch(LogEvent.fetchRequest())
        let draft = RecordDefaults.newDraft(kind: .bottle, bottle: .formula, events: events, now: now, formulaBaby: baby)
        #expect(draft.amountML == 130) // (129 + 114 + 120) / 3 = 121
        #expect(draft.startDate == now)
        #expect(draft.notes.isEmpty)
    }

    @Test func legacyUntypedBottlesUseTheSameRoundedDefaultAsTypedFormula() {
        let (_, context) = TestSupport.makeContext()
        let now = Date(timeIntervalSince1970: 1_700_000_000)
        let baby = Baby.create(name: "Ada", birthDate: now, in: context)
        let legacy = [100.0, 120, 141].enumerated().map { index, amount in
            bottle(context, baby, ml: amount, content: nil,
                   at: now.addingTimeInterval(Double(-(index + 1) * 3600)))
        }
        let expressedMilk = bottle(context, baby, ml: 185, content: .breastMilk, at: now)
        let unknown = bottle(context, baby, ml: 185, content: nil, at: now)
        unknown.bottleContentRaw = "future-type"
        let events = legacy + [expressedMilk, unknown]
        #expect(RecordDefaults.recentFormulaDefault(events: events, baby: baby, now: now) == 130)
        #expect(legacy.allSatisfy { $0.bottleContentRaw == nil }) // no migration or rewrite

        for event in legacy { event.bottleContent = .formula }
        #expect(RecordDefaults.recentFormulaDefault(events: events, baby: baby, now: now) == 130)
    }

    @Test func sparseOrInconsistentIntakeRemainsBlank() {
        let (_, context) = TestSupport.makeContext()
        let now = Date(timeIntervalSince1970: 1_700_000_000)
        let baby = Baby.create(name: "Ada", birthDate: now, in: context)
        let tiny = bottle(context, baby, ml: 11, content: .formula, at: now)
        let partial = bottle(context, baby, ml: 22, content: .formula, at: now.addingTimeInterval(-3_600))
        let full = bottle(context, baby, ml: 150, content: .formula, at: now.addingTimeInterval(-7_200))
        #expect(RecordDefaults.newDraft(kind: .bottle, events: [tiny], now: now, formulaBaby: baby).amountML == 0)
        #expect(RecordDefaults.newDraft(kind: .bottle, events: [tiny, partial, full], now: now, formulaBaby: baby).amountML == 0)
        #expect(tiny.amountML == 11) // valid manually recorded intake is not rewritten
    }

    @Test func clusteredTinyTopUpsAndVeryLargeAmountsDoNotSeedDefaults() {
        let (_, context) = TestSupport.makeContext()
        let now = Date(timeIntervalSince1970: 1_700_000_000)
        let baby = Baby.create(name: "Ada", birthDate: now, in: context)
        let tiny = (1...3).map {
            bottle(context, baby, ml: 11, content: .formula, at: now.addingTimeInterval(Double(-$0 * 3600)))
        }
        let large = (1...3).map {
            bottle(context, baby, ml: 700, content: .formula, at: now.addingTimeInterval(Double(-$0 * 7200)))
        }
        #expect(RecordDefaults.recentFormulaDefault(events: tiny, baby: baby, now: now) == nil)
        #expect(RecordDefaults.recentFormulaDefault(events: large, baby: baby, now: now) == nil)
        #expect(tiny.allSatisfy { $0.amountML == 11 })
        #expect(large.allSatisfy { $0.amountML == 700 })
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
