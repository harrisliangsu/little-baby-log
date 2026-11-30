import Foundation
import Testing
@testable import BabyLogKit

@MainActor
struct DailyTrendPointTests {
    @Test func gapStaysUnknownWhileCrossMidnightSleepShowsOnBothDays() {
        let (_, context) = TestSupport.makeContext()
        let now = TestSupport.utc(2026, 6, 13, 9)
        let baby = Baby.create(name: "Ada", birthDate: TestSupport.utc(2026, 1, 1), in: context)
        let sleep = LogEvent.create(kind: .sleep, for: baby, start: TestSupport.utc(2026, 6, 11, 22), in: context)
        sleep.endDate = TestSupport.utc(2026, 6, 12, 7)
        let measurement = LogEvent.create(kind: .growth, for: baby, start: TestSupport.utc(2026, 6, 10, 10), in: context)
        let idleNursing = LogEvent.create(kind: .breastfeed, for: baby, start: TestSupport.utc(2026, 6, 13, 8), in: context)

        let points = DailyTrendPoint.series(events: [sleep, measurement, idleNursing], days: 4, now: now, calendar: TestSupport.utcCalendar)
        #expect(points.map(\.hasRecords) == [false, true, true, false])
        #expect(points.map { $0.summary.sleep } == [0, 7200, 25200, 0])
        #expect(points.map(\.isToday) == [false, false, false, true])
        #expect(points.last?.summary.feedCount == 0)
    }

    @Test func mixedAndGeneratedChangesUseSeparateDefinitions() throws {
        let (_, context) = TestSupport.makeContext()
        let start = TestSupport.utc(2026, 6, 13, 8)
        let baby = Baby.create(name: "Ada", birthDate: TestSupport.utc(2026, 1, 1), in: context)
        let wet = LogEvent.create(kind: .diaper, for: baby, start: start, in: context)
        wet.diaperKind = .wet
        WetDiaperLink.sync(event: wet, isNew: true, in: context, now: start)
        let mixed = LogEvent.create(kind: .diaper, for: baby, start: start, in: context)
        mixed.diaperKind = .mixed
        let change = LogEvent.create(kind: .diaper, for: baby, start: start, in: context)
        change.diaperKind = .dry
        let records = baby.events?.allObjects.compactMap { $0 as? LogEvent } ?? []
        let points = DailyTrendPoint.series(events: records, days: 1, now: start, calendar: TestSupport.utcCalendar)
        let today = try #require(points.first)
        #expect(today.summary.wetCount == 2)
        #expect(today.summary.dirtyCount == 1)
        #expect(today.summary.diaperChangeCount == 2)
        #expect(today.summary.diaperCount == 3)
    }
}
