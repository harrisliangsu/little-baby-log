import Foundation

public enum DurationFormat {
    /// Clamps any non-finite, negative, or astronomically large interval before Int conversion so formatting never traps.
    static func safeWholeSeconds(_ interval: TimeInterval) -> Int {
        guard interval.isFinite, interval > 0 else { return 0 }
        let maxSafeSeconds = 365.0 * 100.0 * 86_400.0 // 100 years
        return Int(min(interval, maxSafeSeconds).rounded(.down))
    }

    /// "1h 5m", "2h", "12m", "<1m", "0m"
    public static func short(_ interval: TimeInterval) -> String {
        let total = safeWholeSeconds(interval)
        let hours = total / 3600
        let minutes = (total % 3600) / 60
        if hours > 0 {
            return minutes == 0 ? "\(hours)h" : "\(hours)h \(minutes)m"
        }
        if minutes > 0 { return "\(minutes)m" }
        return (interval.isFinite && interval > 0) ? "<1m" : "0m"
    }

    /// Compact with seconds for short spans: "45s", "1m 10s", "5m", "12m", "1h 5m". Never rounds a non-zero span down to zero.
    public static func compact(_ interval: TimeInterval) -> String {
        let total = safeWholeSeconds(interval)
        if total < 60 { return "\((interval.isFinite && interval > 0) ? max(1, total) : 0)s" }
        if total < 600 {
            let seconds = total % 60
            return seconds == 0 ? "\(total / 60)m" : "\(total / 60)m \(seconds)s"
        }
        return short(interval)
    }

    /// "5:09", "1:05:09"
    public static func clock(_ interval: TimeInterval) -> String {
        let total = safeWholeSeconds(interval)
        let hours = total / 3600
        let minutes = (total % 3600) / 60
        let seconds = total % 60
        if hours > 0 {
            return String(format: "%d:%02d:%02d", hours, minutes, seconds)
        }
        return String(format: "%d:%02d", minutes, seconds)
    }
}

public enum BabyAge {
    /// "Born today", "5 days old", "3 weeks, 2 days", "4 months, 1 week", "2 years, 3 months", "Due in 3 days"
    public static func description(birthDate: Date, now: Date = .now, calendar: Calendar = .current) -> String {
        let birthDay = calendar.startOfDay(for: birthDate)
        let today = calendar.startOfDay(for: now)

        if birthDay > today {
            let days = calendar.dateComponents([.day], from: today, to: birthDay).day ?? 0
            return "Due in \(plural(days, "day"))"
        }

        let parts = calendar.dateComponents([.year, .month, .day], from: birthDay, to: today)
        let years = parts.year ?? 0
        let months = parts.month ?? 0
        let days = parts.day ?? 0

        if years >= 1 {
            return join(plural(years, "year"), months > 0 ? plural(months, "month") : nil)
        }
        if months >= 1 {
            let weeks = days / 7
            return join(plural(months, "month"), weeks > 0 ? plural(weeks, "week") : nil)
        }
        if days == 0 { return "Born today" }
        if days < 7 { return "\(plural(days, "day")) old" }
        let weeks = days / 7
        let rest = days % 7
        return join(plural(weeks, "week"), rest > 0 ? plural(rest, "day") : nil)
    }

    private static func plural(_ n: Int, _ unit: String) -> String {
        "\(n) \(unit)\(n == 1 ? "" : "s")"
    }

    private static func join(_ first: String, _ second: String?) -> String {
        second.map { "\(first), \($0)" } ?? first
    }
}

public struct EventDescriber {
    public var volumeUnit: VolumeUnit
    public var unitSystem: UnitSystem
    public var locale: Locale

    public init(volumeUnit: VolumeUnit, unitSystem: UnitSystem, locale: Locale = .current) {
        self.volumeUnit = volumeUnit
        self.unitSystem = unitSystem
        self.locale = locale
    }

    private func chineseMinutes(_ interval: TimeInterval) -> String {
        let total = DurationFormat.safeWholeSeconds(interval)
        let minutes = total / 60
        let seconds = total % 60
        if minutes > 0, seconds == 0 { return "\(minutes)分钟" }
        if minutes > 0 { return "\(minutes)分钟\(seconds)秒" }
        return "\(max(total, (interval.isFinite && interval > 0) ? 1 : 0))秒"
    }

    /// One-line detail for timeline rows. English stays the default so existing checks keep their wording.
    public func summary(for event: LogEvent, now: Date = .now, language: ResolvedLanguage = .en) -> String {
        let zh = language == .zh
        switch event.kind {
        case .sleep:
            let text = DurationFormat.short(event.duration(at: now))
            if event.isRunning { return zh ? "已睡 \(text)" : "Asleep for \(text)" }
            return text

        case .breastfeed:
            var parts: [String] = []
            for side in BreastSide.allCases {
                let seconds = event.breastSeconds(side, at: now)
                if seconds > 0 {
                    let duration = zh ? chineseMinutes(seconds) : DurationFormat.compact(seconds)
                    parts.append("\(zh ? UICopy.side(side, .zh) : side.shortLabel) \(duration)")
                }
            }
            if parts.isEmpty { return event.isRunning ? (zh ? "计时中" : "Timer running") : "" }
            return parts.joined(separator: " · ")

        case .bottle:
            var text = volumeUnit.format(milliliters: event.amountML, locale: locale)
            if let content = event.bottleContent, content != .other {
                text += " " + (zh ? UICopy.bottle(content, .zh) : content.title.lowercased())
            }
            return text

        case .solids:
            return event.foodName ?? ""

        case .diaper:
            if let detail = event.stoolDetail.localizedSummary(language) { return detail }
            return event.diaperKind.map { zh ? UICopy.diaper($0, .zh) : $0.title } ?? ""

        case .pump:
            var parts: [String] = []
            if event.leftML > 0 { parts.append((zh ? "左 " : "L ") + volumeUnit.format(milliliters: event.leftML, locale: locale)) }
            if event.rightML > 0 { parts.append((zh ? "右 " : "R ") + volumeUnit.format(milliliters: event.rightML, locale: locale)) }
            return parts.joined(separator: " · ")

        case .growth:
            var parts: [String] = []
            if event.weightKg > 0 { parts.append(unitSystem.formatWeight(kilograms: event.weightKg, locale: locale)) }
            if event.lengthCm > 0 { parts.append(unitSystem.formatLength(centimeters: event.lengthCm, locale: locale)) }
            if event.headCm > 0 {
                parts.append((zh ? "头围 " : "head ") + unitSystem.formatLength(centimeters: event.headCm, locale: locale))
            }
            return parts.joined(separator: " · ")

        case .water:
            return volumeUnit.format(milliliters: event.amountML, locale: locale)
        case .temperature:
            guard event.temperatureC > 0 else { return "" }
            return event.temperatureC.formatted(.number.precision(.fractionLength(0...2)).locale(locale)) + " °C"
        case .supplement, .vaccine:
            return event.activityName
        case .memo:
            return "" // The timeline already displays the notes below the summary.
        case .bath, .outing, .custom:
            let seconds = event.duration(at: now)
            let duration = event.isRunning ? (zh ? "计时中" : "Timer running") :
                (seconds > 0 ? (zh ? chineseMinutes(seconds) : DurationFormat.compact(seconds)) : "")
            return [event.activityName, duration].filter { !$0.isEmpty }.joined(separator: " · ")
        case .medicine:
            return [event.medicineName, event.dose]
                .compactMap { $0 }
                .filter { !$0.isEmpty }
                .joined(separator: " · ")
        }
    }
}
