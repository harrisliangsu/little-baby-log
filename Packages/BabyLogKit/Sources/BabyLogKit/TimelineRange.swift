import Foundation

/// Date window for a category timeline. All boundaries use the caller's calendar,
/// so a record at 23:30 stays on that local day.
public enum TimelineRange: Equatable, Sendable {
    case today
    case yesterday
    case last7Days
    case all
    case day(Date)

    public func contains(_ date: Date, now: Date, calendar: Calendar) -> Bool {
        switch self {
        case .all:
            return true
        case .today:
            return calendar.isDate(date, inSameDayAs: now)
        case .yesterday:
            guard let yesterday = calendar.date(byAdding: .day, value: -1, to: calendar.startOfDay(for: now)) else { return false }
            return calendar.isDate(date, inSameDayAs: yesterday)
        case .last7Days:
            let start = calendar.date(byAdding: .day, value: -6, to: calendar.startOfDay(for: now)) ?? now
            return date >= start && date <= now.addingTimeInterval(60)
        case .day(let day):
            return calendar.isDate(date, inSameDayAs: day)
        }
    }
}

public enum HomeCardMatch {
    public static func card(for event: LogEvent) -> HomeCard? {
        switch event.kind {
        case .breastfeed: return .breast
        case .bottle where event.bottleContent == .formula: return .formula
        case .bottle where event.bottleContent == .breastMilk: return .breastBottle
        case .diaper where event.diaperKind?.isWet == true: return .wet
        case .diaper where event.diaperKind?.isDirty == true: return .dirty
        case .diaper where event.diaperKind == .dry: return .diaperChange
        case .bottle, .diaper: return nil
        default: return HomeCard.allCases.first { $0.eventKind == event.kind }
        }
    }

    /// Mixed diapers appear in both the wet and dirty timelines.
    public static func matches(_ event: LogEvent, card: HomeCard) -> Bool {
        guard event.kind == card.eventKind else { return false }
        switch card {
        case .formula: return event.bottleContent == .formula
        case .breastBottle: return event.bottleContent == .breastMilk
        case .wet: return event.diaperKind?.isWet == true
        case .dirty: return event.diaperKind?.isDirty == true
        case .diaperChange: return event.diaperKind == .dry
        default: return true
        }
    }

    public static func recordedCards(in events: [LogEvent]) -> Set<HomeCard> {
        var result = Set<HomeCard>()
        for event in events {
            if let card = card(for: event) { result.insert(card) }
            if event.kind == .diaper, event.diaperKind == .mixed { result.insert(.dirty) }
        }
        return result
    }
}
