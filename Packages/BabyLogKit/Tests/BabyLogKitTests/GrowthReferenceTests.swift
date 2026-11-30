import Foundation
import Testing
@testable import BabyLogKit

struct GrowthReferenceTests {
    @Test func officialSpotChecks() {
        let cases: [(GrowthReferenceStandard, GrowthMetric, GrowthReferenceSex, Double, Double)] = [
            // WS/T 423—2022 A.1, A.2, A.3, A.4, A.11 and A.12 birth/month values.
            (.china, .weight, .male, 0, 3.5),
            (.china, .weight, .female, 6, 7.8),
            (.china, .length, .male, 24, 88.2),
            (.china, .length, .female, 0, 50.3),
            (.china, .head, .male, 36, 49.3),
            (.china, .head, .female, 0, 33.9),
            // WHO expanded age-specific tables, day-zero medians in kg or cm.
            (.who, .weight, .male, 0, 3.346),
            (.who, .weight, .female, 0, 3.232),
            (.who, .length, .male, 0, 49.884),
            (.who, .length, .female, 0, 49.148),
            (.who, .head, .male, 0, 34.462),
            (.who, .head, .female, 0, 33.879),
        ]
        for (standard, metric, sex, month, expected) in cases {
            let points = standard.reference(for: metric, sex: sex)
            #expect(points.first { $0.ageMonths == month && $0.percentile == 50 }?.metricValue == expected)
            #expect(points.first?.ageMonths == 0)
            if standard == .china {
                #expect(points.last?.ageMonths == (metric == .head ? 36 : 81))
            } else {
                let maxAge = points.last?.ageMonths ?? 0
                #expect((59.9...60.0).contains(maxAge))
            }
            for group in Dictionary(grouping: points, by: \.ageMonths).values {
                #expect(group.map(\.percentile) == GrowthReferenceStandard.percentiles)
                #expect(group.map(\.metricValue) == group.map(\.metricValue).sorted())
            }
        }
    }

    @Test func birthsCalendarBoundariesAndInvalidValues() {
        let calendar = TestSupport.utcCalendar
        let birth = TestSupport.utc(2024, 1, 31, 18)
        #expect(GrowthAge.months(birthDate: birth, measurementDate: TestSupport.utc(2024, 1, 31), calendar: calendar) == 0)
        #expect(GrowthAge.months(birthDate: birth, measurementDate: TestSupport.utc(2024, 1, 30), calendar: calendar) == nil)
        #expect(GrowthAge.months(birthDate: birth, measurementDate: TestSupport.utc(2024, 2, 29), calendar: calendar) == 1)
        #expect(GrowthAge.months(birthDate: birth, measurementDate: TestSupport.utc(2024, 3, 31), calendar: calendar) == 2)
        #expect(GrowthAge.months(birthDate: birth, measurementDate: TestSupport.utc(2024, 2, 1), calendar: calendar, meanMonth: true) == 1 / 30.4375)
        #expect(GrowthMetric.weight.value(lengthCM: 60, weightKG: 5.1, headCM: 42) == 5.1)
        #expect(GrowthMetric.length.value(lengthCM: 0, weightKG: 5.1, headCM: 42) == nil)
        #expect(GrowthMetric.head.value(lengthCM: 60, weightKG: 5.1, headCM: .infinity) == nil)
    }
}
