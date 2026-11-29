import Foundation

/// A relative delay for a one-time reminder attached to the record form, not a recurring rule.
public struct RecordReminderDelay: Equatable, Sendable {
    public static let dayRange = 0...30
    public static let hourRange = 0...23
    public static let minuteRange = 0...59
    public var days: Int
    public var hours: Int
    public var minutes: Int

    public init(days: Int = 0, hours: Int = 0, minutes: Int = 1) {
        self.days = days
        self.hours = hours
        self.minutes = minutes
    }

    public var interval: TimeInterval? {
        guard Self.dayRange.contains(days), Self.hourRange.contains(hours),
              Self.minuteRange.contains(minutes) else { return nil }
        let total = days * 1_440 + hours * 60 + minutes
        return total > 0 ? TimeInterval(total * 60) : nil
    }

    public func fireDate(after now: Date) -> Date? {
        interval.map { now.addingTimeInterval($0) }
    }
}
