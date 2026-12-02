import CoreData
import Foundation
import Testing
@testable import BabyLogKit

@MainActor
struct StoolDetailTests {
    @Test func newAndLegacyStoolRecordsHaveNoInventedDetails() {
        let (_, context) = TestSupport.makeContext()
        let baby = Baby.create(name: "Ada", birthDate: .now, in: context)
        let record = LogEvent.create(kind: .diaper, for: baby, in: context)
        record.diaperKind = .dirty
        #expect(EventDraft(event: record).stoolDetail == .empty)
        #expect(EventDraft(card: .dirty).stoolDetail.localizedSummary(.zh) == nil)
        #expect(StoolDetail.reading("{\"items\":[]}").isEmpty)
        #expect(StoolDetail.reading("stool.v1:{\"amount\":\"small\",\"shade\":\"future-value\"}").amount == .small)
    }

    @Test func detailsSurviveSavingAndAppearInHistoryAndToday() throws {
        let (persistence, context) = TestSupport.makeContext()
        let time = TestSupport.utc(2026, 11, 29, 12)
        let baby = Baby.create(name: "Ada", birthDate: time, in: context)
        let record = LogEvent.create(kind: .diaper, for: baby, start: time, in: context)
        var draft = EventDraft(card: .dirty, now: time)
        let expected = StoolDetail(amount: .medium, texture: .pasty, shade: .yellow)
        draft.stoolDetail = expected
        draft.apply(to: record)
        try context.save()

        let reader = persistence.container.newBackgroundContext()
        let rowID = record.objectID
        try reader.performAndWait {
            let saved = try reader.savedRecord(rowID, as: LogEvent.self)
            #expect(EventDraft(event: saved).stoolDetail == expected)
            let description = EventDescriber(volumeUnit: .milliliters, unitSystem: .metric)
            #expect(description.summary(for: saved, language: .zh) == "量中等 · 糊状 · 黄色")
            let rollup = CareRollup.make(events: [saved], now: time)
            let card = CardFaces.make(card: .dirty, care: rollup, detailed: false, language: .en, volume: .milliliters, now: time)
            #expect(card.primary == Copy.ago(time, now: time, .en))
            #expect(card.measurement == "Medium · Pasty · Yellow")
            #expect(card.detail == nil)
        }
        draft.diaperKind = .wet
        draft.apply(to: record)
        #expect(record.stoolDetail.isEmpty)
        #expect(record.solidsDetail == nil)
    }

    @Test func aNewBlankStoolDoesNotShowOlderObservations() {
        let (_, context) = TestSupport.makeContext()
        let time = TestSupport.utc(2026, 11, 29, 12)
        let baby = Baby.create(name: "Ada", birthDate: time, in: context)
        let old = LogEvent.create(kind: .diaper, for: baby, start: time.addingTimeInterval(-600), in: context)
        old.diaperKind = .dirty
        old.stoolDetail = StoolDetail(shade: .brown)
        let latest = LogEvent.create(kind: .diaper, for: baby, start: time, in: context)
        latest.diaperKind = .mixed
        let rollup = CareRollup.make(events: [old, latest], now: time)
        #expect(rollup.lastDirtyAt == time)
        #expect(rollup.lastStoolDetail == nil)
    }
}
