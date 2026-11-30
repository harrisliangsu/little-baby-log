import Foundation

public enum GrowthMetric: String, CaseIterable, Identifiable, Sendable {
    case length, weight, head

    public var id: String { rawValue }

    public func label(_ language: ResolvedLanguage) -> String {
        switch (self, language) {
        case (.length, .zh): "身高"
        case (.weight, .zh): "体重"
        case (.head, .zh): "头围"
        case (.length, .en): "Length / height"
        case (.weight, .en): "Weight"
        case (.head, .en): "Head"
        }
    }

    public func value(lengthCM: Double, weightKG: Double, headCM: Double) -> Double? {
        let value: Double
        switch self {
        case .length: value = lengthCM
        case .weight: value = weightKG
        case .head: value = headCM
        }
        return value.isFinite && value > 0 && value <= 1_000_000_000 ? value : nil
    }
}

public enum GrowthReferenceSex: String, Sendable {
    case male, female
}

public struct GrowthReferencePoint: Equatable, Sendable {
    public let ageMonths: Double
    public let percentile: Int
    /// Centimeters for length/height and head circumference; kilograms for weight.
    public let metricValue: Double

    public var series: String { "P\(percentile)" }
}

public enum GrowthReferenceStandard: String, CaseIterable, Identifiable, Sendable {
    case china, who

    public var id: String { rawValue }

    public func label(_ language: ResolvedLanguage) -> String {
        switch self {
        case .china: language == .zh ? "中国" : "China"
        case .who: "WHO"
        }
    }

    public func source(for metric: GrowthMetric) -> URL {
        let text: String
        switch (self, metric) {
        case (.china, _):
            text = "https://www.nhc.gov.cn/wjw/c100179/202211/5522cdcd113a4c3a89e0acf318818460/files/1733125082501_81468.pdf"
        case (.who, .length):
            text = "https://www.who.int/tools/child-growth-standards/standards/length-height-for-age"
        case (.who, .weight):
            text = "https://www.who.int/tools/child-growth-standards/standards/weight-for-age"
        case (.who, .head):
            text = "https://www.who.int/tools/child-growth-standards/standards/head-circumference-for-age"
        }
        return URL(string: text)!
    }

    public func reference(for metric: GrowthMetric, sex: GrowthReferenceSex) -> [GrowthReferencePoint] {
        let rows = GrowthReferenceTables.table(standard: self, metric: metric, sex: sex)
        return rows.flatMap { row -> [GrowthReferencePoint] in
            Self.percentiles.enumerated().map { index, percentile in
                GrowthReferencePoint(ageMonths: row[0], percentile: percentile, metricValue: row[index + 1])
            }
        }
    }

    public static let percentiles = [3, 25, 50, 75, 97]
}

public enum GrowthAge {
    public static var civilCalendar: Calendar {
        var calendar = Calendar(identifier: .gregorian)
        calendar.timeZone = .current
        return calendar
    }

    /// Calendar age for plotting. The birthday is a civil date; 0 is the entire birth day.
    /// Fractional months are proportional to the number of days in that child's calendar month.
    public static func months(birthDate: Date, measurementDate: Date, calendar: Calendar = GrowthAge.civilCalendar,
                              meanMonth: Bool = false) -> Double? {
        let birth = calendar.startOfDay(for: birthDate)
        let day = calendar.startOfDay(for: measurementDate)
        guard birth <= day else { return nil }
        if meanMonth {
            return calendar.dateComponents([.day], from: birth, to: day).day.map { Double($0) / 30.4375 }
        }
        guard let initialMonths = calendar.dateComponents([.month], from: birth, to: day).month else { return nil }
        var completed = initialMonths
        // Calendar components and adding months can disagree at a month-end birthday.
        if let next = calendar.date(byAdding: .month, value: completed + 1, to: birth), next <= day {
            completed += 1
        }
        guard let start = calendar.date(byAdding: .month, value: completed, to: birth),
              let end = calendar.date(byAdding: .month, value: completed + 1, to: birth),
              let elapsedDays = calendar.dateComponents([.day], from: start, to: day).day,
              let spanDays = calendar.dateComponents([.day], from: start, to: end).day,
              spanDays > 0 else { return nil }
        return Double(completed) + Double(elapsedDays) / Double(spanDays)
    }
}
