import Foundation

/// Home cards give the last recorded time its own visual treatment. A measurement is
/// optional, even if an older imported record carries a real timestamp but no amount.
public struct CardFace: Equatable, Sendable {
    public var primary: String
    public var measurement: String?
    public var detail: String?
    public var rollingDetail: String?

    public init(primary: String, measurement: String? = nil, detail: String? = nil, rollingDetail: String? = nil) {
        self.primary = primary
        self.measurement = measurement
        self.detail = detail
        self.rollingDetail = rollingDetail
    }
}

public enum CardFaces {
    public static func make(
        card: HomeCard,
        care: CareRollup,
        detailed: Bool,
        language: ResolvedLanguage,
        volume: VolumeUnit,
        now: Date
    ) -> CardFace {
        func age(_ date: Date?) -> String {
            date.map { Copy.ago($0, now: now, language) } ?? Copy.none(language)
        }
        func amount(_ value: Double?) -> String? {
            guard let value, value.isFinite, value > 0 else { return nil }
            return Copy.amount(value, unit: volume, language)
        }
        func duration(_ value: TimeInterval?) -> String? {
            guard let value, value.isFinite, value > 0 else { return nil }
            return Copy.duration(value, language)
        }
        func total(_ count: Int, value: String? = nil) -> String? {
            guard detailed, count > 0 || value != nil else { return nil }
            return [count > 0 ? Copy.count(count, language) : nil, value].compactMap { $0 }.joined(separator: " · ")
        }
        switch card {
        case .formula:
            return CardFace(primary: age(care.lastFormulaAt), measurement: amount(care.lastFormulaML),
                            detail: total(care.today.formulaCount, value: amount(care.today.formulaML)),
                            rollingDetail: total(care.last24Hours.formulaCount, value: amount(care.last24Hours.formulaML)))
        case .breast:
            return CardFace(primary: age(care.lastBreastAt), measurement: duration(care.lastBreastSeconds),
                            detail: total(care.today.breastCount), rollingDetail: total(care.last24Hours.breastCount))
        case .wet:
            return CardFace(primary: age(care.lastWetAt), detail: total(care.today.wetCount),
                            rollingDetail: total(care.last24Hours.wetCount))
        case .dirty:
            return CardFace(primary: age(care.lastDirtyAt), measurement: care.lastStoolDetail?.localizedSummary(language),
                            detail: total(care.today.dirtyCount), rollingDetail: total(care.last24Hours.dirtyCount))
        case .diaperChange:
            return CardFace(primary: age(care.lastDiaperChangeAt), detail: total(care.today.diaperChangeCount),
                            rollingDetail: total(care.last24Hours.diaperChangeCount))
        case .sleep:
            let elapsed = care.lastSleepAt.flatMap { duration(now.timeIntervalSince($0)) }
            return CardFace(primary: care.sleepRunning ? (elapsed ?? age(care.lastSleepAt)) : age(care.lastSleepAt),
                            measurement: care.sleepRunning ? Copy.sleeping(language) : duration(care.lastSleepSeconds),
                            detail: total(care.today.sleepCount, value: duration(care.today.sleepSeconds)),
                            rollingDetail: total(care.last24Hours.sleepCount, value: duration(care.last24Hours.sleepSeconds)))
        default:
            return CardFace(primary: Copy.none(language))
        }
    }
}

public enum LogTimeShortcut: Int, CaseIterable, Sendable {
    case now = 0
    case tenMinutes = 10
    case twentyMinutes = 20

    /// Anchored to `now` and the calendar, so twenty minutes before midnight is the previous day.
    public func date(from now: Date, calendar: Calendar = .current) -> Date {
        calendar.date(byAdding: .minute, value: -rawValue, to: now) ?? now
    }
}

public enum AmountShortcuts {
    /// Nearby sizes when this baby has a real last amount. Otherwise common sizes, not a pretended last feed.
    /// `yesterdayRounded` is that baby's same bottle type, averaged over yesterday and raised to the next 10 ml.
    /// It is a logging shortcut, not a feeding recommendation. Missing days add nothing, including 0.
    public static func milliliters(around last: Double?, yesterdayRounded: Double? = nil) -> [Double] {
        var values: [Double] = []
        if let yesterdayRounded, let kept = positive(yesterdayRounded) {
            values.append(kept)
        }
        if let last, last > 0 {
            values.append(contentsOf: [last - 30, last, last + 30])
        } else {
            values.append(contentsOf: [60, 90, 120, 150])
        }
        return uniquePositive(values)
    }

    /// Smallest multiple of 10 ml that is still at least `average`. An exact ten stays put. 83 becomes 90.
    /// Zero, negative, and non-finite values return nil so the form does not offer 0 or NaN.
    public static func roundedUpToTen(_ average: Double) -> Double? {
        guard average.isFinite, average > 0 else { return nil }
        let scaled = average / 10
        let nearest = scaled.rounded()
        let steps = abs(scaled - nearest) < 0.000_001 ? nearest : scaled.rounded(.up)
        let value = steps * 10
        return positive(value)
    }

    /// Yesterday's local calendar day, for this baby and this bottle content only.
    /// Other babies, other contents, non-bottles, empty amounts, and deleted rows are left out.
    public static func yesterdayRoundedMilliliters(
        events: [LogEvent],
        baby: Baby,
        content: BottleContent,
        now: Date,
        calendar: Calendar
    ) -> Double? {
        let startOfToday = calendar.startOfDay(for: now)
        guard let startOfYesterday = calendar.date(byAdding: .day, value: -1, to: startOfToday) else { return nil }
        let amounts = events.compactMap { event -> Double? in
            guard !event.isDeleted else { return nil }
            guard event.baby?.objectID == baby.objectID else { return nil }
            guard event.kind == .bottle, event.bottleContent == content else { return nil }
            guard event.amountML.isFinite, event.amountML > 0 else { return nil }
            guard let date = event.startDate, date >= startOfYesterday, date < startOfToday else { return nil }
            return event.amountML
        }
        guard !amounts.isEmpty else { return nil }
        return roundedUpToTen(amounts.reduce(0, +) / Double(amounts.count))
    }

    private static func positive(_ value: Double) -> Double? {
        guard value.isFinite, value > 0 else { return nil }
        return value
    }

    private static func uniquePositive(_ values: [Double]) -> [Double] {
        var seen = Set<Int>()
        var result: [Double] = []
        for value in values where value > 0 && value.isFinite {
            let key = Int(value.rounded())
            if seen.insert(key).inserted { result.append(value) }
        }
        return result
    }
}

public enum FormulaAmountSeed {
    /// Newest-first events for one baby. Only a positive formula bottle counts.
    public static func milliliters(newestFirst events: [LogEvent]) -> Double? {
        events.first { HomeCardMatch.matches($0, card: .formula) && $0.amountML > 0 }?.amountML
    }
}
