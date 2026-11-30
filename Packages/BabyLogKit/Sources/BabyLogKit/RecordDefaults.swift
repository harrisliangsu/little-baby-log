import Foundation
import CoreData

/// Which saved fields a new record may copy. Time, ids, notes, and measurements start fresh.
public enum RecordDefaults {
    public static func newDraft(
        kind: EventKind,
        bottle: BottleContent? = nil,
        diaper: DiaperKind? = nil,
        events: [LogEvent],
        now: Date,
        formulaBaby: Baby? = nil
    ) -> EventDraft {
        var draft = EventDraft(kind: kind, now: now)
        draft.notes = ""
        switch kind {
        case .bottle:
            let content = bottle ?? .formula
            draft.bottleContent = content
            draft.startDate = now
            draft.endDate = nil
            draft.amountML = amount(content: content, events: events, now: now, baby: formulaBaby) ?? 0
        case .solids:
            draft.startDate = now
            draft.endDate = nil
            if let last = latest(kind: .solids, events: events) {
                draft.solids = SolidsDetail.reading(foodName: last.foodName, json: last.solidsDetail).reused()
                draft.foodName = draft.solids.namesSummary
            }
        case .medicine:
            draft.startDate = now
            draft.endDate = nil
            draft.medicineName = latest(kind: .medicine, events: events)?.medicineName ?? ""
            draft.dose = ""
        case .diaper:
            draft.startDate = now
            draft.endDate = nil
            draft.diaperKind = diaper ?? .wet
        case .sleep:
            draft.startDate = now.addingTimeInterval(-3600)
            draft.endDate = now
        case .breastfeed:
            draft.startDate = now
            draft.endDate = now
            draft.leftSeconds = 0
            draft.rightSeconds = 0
            draft.lastSide = nil
        case .pump:
            draft.startDate = now
            draft.leftML = 0
            draft.rightML = 0
            draft.pumpDuration = 0
        case .growth:
            draft.startDate = now
            draft.weightKg = 0
            draft.lengthCm = 0
            draft.headCm = 0
        }
        return draft
    }

    private static func latest(kind: EventKind, events: [LogEvent]) -> LogEvent? {
        events.filter { $0.kind == kind }.max { ($0.startDate ?? .distantPast) < ($1.startDate ?? .distantPast) }
    }

    private static func amount(content: BottleContent, events: [LogEvent], now: Date, baby: Baby?) -> Double? {
        if content == .formula {
            return recentFormulaDefault(events: events, baby: baby, now: now)
        }
        return events
            .filter { $0.kind == .bottle && ($0.bottleContent ?? .formula) == content && $0.amountML > 0 }
            .max { ($0.startDate ?? .distantPast) < ($1.startDate ?? .distantPast) }?
            .amountML
    }

    /// A logging convenience, not a feeding recommendation. Use up to 12 distinct
    /// recent intakes for one baby, excluding partial-feed/outlier amounts before averaging.
    public static func recentFormulaDefault(events: [LogEvent], baby: Baby?, now: Date) -> Double? {
        struct Sample: Hashable {
            let date: Date
            let amount: Double
        }
        let recentCutoff = now.addingTimeInterval(-14 * 86_400)
        // Confidence window for an automatic default only. Tiny top-ups and unusually
        // large entries are valid manual records but are not used to seed a full-feed
        // logging field. These are product guardrails, not pediatric limits.
        let prefillConfidenceML = 20.0...350.0
        // A missing type is the legacy formula default. Do not assume that a
        // non-empty, unrecognized type (for example, one from a newer client) is formula.
        let formula = events.filter {
            !$0.isDeleted && $0.kind == .bottle &&
            ($0.bottleContent == .formula || $0.bottleContentRaw == nil) &&
            $0.amountML.isFinite && prefillConfidenceML.contains($0.amountML)
        }
        // Existing batch callers may pass the history for one baby without an explicit owner.
        // Never average across babies when the caller hasn't identified which baby is intended.
        let candidateIDs = Set(formula.compactMap { $0.baby?.objectID })
        guard let owner = baby?.objectID ?? (candidateIDs.count == 1 ? candidateIDs.first : nil) else {
            return nil
        }
        let samples = formula.compactMap { event -> Sample? in
            guard event.baby?.objectID == owner, let date = event.startDate,
                  date >= recentCutoff, date <= now else { return nil }
            return Sample(date: date, amount: event.amountML)
        }
        var seenDates = Set<Sample>()
        let unique = samples.sorted { $0.date > $1.date }.filter { seenDates.insert($0).inserted }
        let amounts = unique.prefix(12).map(\.amount).sorted()
        guard amounts.count >= 3 else { return nil }
        let middle = amounts.count / 2
        let median = amounts.count.isMultiple(of: 2) ? (amounts[middle - 1] + amounts[middle]) / 2 : amounts[middle]
        let ordinary = amounts.filter { $0 >= median * 0.5 && $0 <= median * 1.5 }
        guard ordinary.count >= 3, ordinary.count * 2 > amounts.count else { return nil }
        return AmountShortcuts.roundedUpToTen(ordinary.reduce(0, +) / Double(ordinary.count))
    }
}
