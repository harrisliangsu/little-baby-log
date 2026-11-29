import Foundation

/// One local calendar day in the daily care comparison. An empty day is unknown, not zero activity.
public struct DailyTrendPoint: Equatable, Identifiable {
    public var id: Date { day }
    public let day: Date
    public let end: Date
    public let isToday: Bool
    public let hasRecords: Bool
    public let summary: DaySummary

    public static func series(
        events: [LogEvent],
        days: Int,
        now: Date = .now,
        calendar: Calendar = .current
    ) -> [DailyTrendPoint] {
        let today = calendar.startOfDay(for: now)
        let care = events.filter { event in
            guard let start = event.startDate, start <= now, event.kind != .growth else { return false }
            // An opened nursing timer does not count as a feed before either side starts.
            if event.kind == .breastfeed, event.isRunning, event.activeSide == nil,
               event.lastSide == nil, event.totalBreastSeconds(at: now) == 0 { return false }
            return true
        }

        return (0..<min(max(days, 1), 366)).reversed().compactMap { offset in
            guard let day = calendar.date(byAdding: .day, value: -offset, to: today),
                  let end = calendar.date(byAdding: .day, value: 1, to: day) else { return nil }
            let summary = DaySummary(events: care, interval: DateInterval(start: day, end: end), now: now)
            // A sleep that started a previous day still makes the current day a recorded day.
            let hasRecords = summary.sleep > 0 || care.contains { event in
                guard let start = event.startDate else { return false }
                return start >= day && start < end
            }
            return DailyTrendPoint(day: day, end: end, isToday: offset == 0, hasRecords: hasRecords, summary: summary)
        }
    }
}
