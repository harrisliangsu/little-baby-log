import Foundation
import Testing
@testable import BabyLogKit

struct FormulaFeedingReferenceTests {
    @Test func onlyReportsDailyReferenceWithinAgeBoundary() throws {
        var calendar = Calendar(identifier: .gregorian)
        calendar.timeZone = TimeZone(secondsFromGMT: 0)!
        let birth = try #require(calendar.date(from: DateComponents(year: 2025, month: 2, day: 14)))
        let oneMonth = try #require(calendar.date(byAdding: .month, value: 1, to: birth))
        let sixMonths = try #require(calendar.date(byAdding: .month, value: 6, to: birth))
        let nextYear = try #require(calendar.date(byAdding: .month, value: 12, to: birth))
        let estimate = FormulaFeedingReference(birth: birth, latestWeightKg: 5, now: oneMonth, calendar: calendar)
        #expect(estimate?.ageMonths == 1)
        #expect(estimate?.dailyWeightReferenceML == 830)
        #expect(FormulaFeedingReference(birth: birth, latestWeightKg: 10, now: oneMonth, calendar: calendar)?.dailyWeightReferenceML == nil)
        #expect(FormulaFeedingReference(birth: birth, latestWeightKg: .infinity, now: oneMonth, calendar: calendar)?.weightKg == nil)
        #expect(FormulaFeedingReference(birth: birth, latestWeightKg: 5, now: sixMonths, calendar: calendar)?.dailyWeightReferenceML == nil)
        #expect(FormulaFeedingReference(birth: birth, latestWeightKg: 5, now: nextYear, calendar: calendar) == nil)
    }
}
