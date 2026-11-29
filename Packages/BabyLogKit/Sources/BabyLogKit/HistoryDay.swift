import CoreData
import Foundation

/// Daily list buckets, newest first. Point events belong to their start day; a
/// sleep also belongs to each day it overlaps so those days can show their share.
public struct HistoryDay: Identifiable {
    public let interval: DateInterval
    public let events: [LogEvent]
    public var id: Date { interval.start }

    public func summary(now: Date) -> DaySummary {
        DaySummary(events: events, interval: interval, now: now)
    }

    public static func group<S: Sequence>(
        _ events: S, calendar: Calendar = .current, now: Date = .now
    ) -> [HistoryDay] where S.Element == LogEvent {
        let horizon = now.addingTimeInterval(60)
        var byDay: [Date: [LogEvent]] = [:]
        for event in events {
            guard !event.isDeleted, let start = event.startDate, start <= horizon else { continue }
            var day = calendar.startOfDay(for: start)
            byDay[day, default: []].append(event)
            guard event.kind == .sleep else { continue }
            let end = min(event.endDate ?? now, now)
            // Advance by civil days, not 86,400 seconds, to handle DST.
            while let next = calendar.dateInterval(of: .day, for: day)?.end, next > day, next < end {
                byDay[next, default: []].append(event)
                day = next
            }
        }

        return byDay.keys.sorted(by: >).compactMap { day in
            guard let interval = calendar.dateInterval(of: .day, for: day), let events = byDay[day] else { return nil }
            return HistoryDay(interval: interval, events: events)
        }
    }
}
