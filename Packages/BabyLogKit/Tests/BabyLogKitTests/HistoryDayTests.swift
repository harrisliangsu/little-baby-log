import Foundation
import Testing
@testable import BabyLogKit

@MainActor
struct HistoryDayTests {
    @Test func groupsNewestFirstAndCountsCarryoverWithoutDuplicatingPointRecords() {
        let (_, context) = TestSupport.makeContext()
        var calendar = Calendar(identifier: .gregorian)
        calendar.timeZone = TimeZone(secondsFromGMT: 0)!
        let day1 = TestSupport.utc(2026, 3, 9)
        let day2 = TestSupport.utc(2026, 3, 10)
        let day3 = TestSupport.utc(2026, 3, 11)
        let now = TestSupport.utc(2026, 3, 11, 6)
        let baby = Baby.create(name: "Summary fixture", birthDate: day1, in: context)
        let sleep = LogEvent.create(kind: .sleep, for: baby, start: TestSupport.utc(2026, 3, 9, 22), in: context)
        sleep.endDate = now
        let bottle = LogEvent.create(kind: .bottle, for: baby, start: day2, in: context)
        bottle.amountML = 120

        let days = HistoryDay.group([bottle, sleep], calendar: calendar, now: now)
        #expect(days.map(\.id) == [day3, day2, day1])
        let summaries = days.map { $0.summary(now: now) }
        let actualSleep: [TimeInterval] = summaries.map(\.sleep)
        let expectedSleep: [TimeInterval] = [21_600, 86_400, 7_200]
        let actualBottle: [Double] = summaries.map(\.bottleML)
        let expectedBottle: [Double] = [0, 120, 0]
        #expect(actualSleep == expectedSleep)
        #expect(actualBottle == expectedBottle)
    }

    @Test func doesNotCreateAnExtraDayForMidnightWakeAndIgnoresFutureRows() {
        let (_, context) = TestSupport.makeContext()
        var calendar = Calendar(identifier: .gregorian)
        calendar.timeZone = TimeZone(secondsFromGMT: 0)!
        let day = TestSupport.utc(2026, 3, 9)
        let midnight = TestSupport.utc(2026, 3, 10)
        let baby = Baby.create(name: "Summary fixture", birthDate: day, in: context)
        let sleep = LogEvent.create(kind: .sleep, for: baby, start: TestSupport.utc(2026, 3, 9, 23), in: context)
        sleep.endDate = midnight
        let future = LogEvent.create(kind: .bottle, for: baby, start: TestSupport.utc(2026, 3, 11), in: context)

        let days = HistoryDay.group([future, sleep], calendar: calendar, now: midnight)
        #expect(days.map(\.id) == [day])
        #expect(days.first?.summary(now: midnight).sleep == 3600)
        #expect(HistoryDay.group([], calendar: calendar, now: midnight).isEmpty)
    }
}
