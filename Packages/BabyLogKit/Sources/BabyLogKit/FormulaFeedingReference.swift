import Foundation

/// General education for logging. These are not an individual prescription or a
/// mixing recipe and must never prefill or be written as consumed volume.
public struct FormulaFeedingReference: Equatable {
    public let ageMonths: Int
    public let firstWeek: Bool
    public let weightKg: Double?
    public let dailyWeightReferenceML: Int?

    public init?(birth: Date?, latestWeightKg: Double?, now: Date, calendar: Calendar = .current) {
        guard let birth else { return nil }
        let start = calendar.startOfDay(for: birth)
        let today = calendar.startOfDay(for: now)
        guard start <= today,
              let months = calendar.dateComponents([.month], from: start, to: today).month,
              let days = calendar.dateComponents([.day], from: start, to: today).day,
              months < 12 else { return nil }
        ageMonths = months
        firstWeek = days < 7
        let safeWeight = latestWeightKg.flatMap { $0.isFinite && (1...25).contains($0) ? $0 : nil }
        weightKg = safeWeight
        // AAP HealthyChildren: average ~75 mL per pound per day for formula-fed
        // infants. Use only in this age band; it is not a per-feed target.
        let estimate = safeWeight.map { $0 / 0.45359237 * 75 }
        dailyWeightReferenceML = (1..<6).contains(months)
            ? estimate.flatMap { $0 <= 960 ? Int(($0 / 10).rounded()) * 10 : nil }
            : nil
    }
}
