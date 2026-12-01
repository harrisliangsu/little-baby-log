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
        case .temperature, .water, .supplement, .vaccine, .memo, .bath, .outing, .custom:
            break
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
            return formulaStartML(events: events, baby: baby, now: now)
        }
        return events
            .filter { $0.kind == .bottle && ($0.bottleContent ?? .formula) == content && $0.amountML > 0 }
            .max { ($0.startDate ?? .distantPast) < ($1.startDate ?? .distantPast) }?
            .amountML
    }

    /// Logging shortcuts only. The last credible entry must be the same baby's formula.
    /// Legacy bottles with no content tag were formula; unknown tags are not inferred.
    public static func formulaStartML(events: [LogEvent], baby: Baby?, now: Date) -> Double {
        let candidates = events.filter {
            guard !$0.isDeleted, $0.kind == .bottle,
                  ($0.bottleContent == .formula || $0.bottleContentRaw == nil),
                  let date = $0.startDate, date <= now else { return false }
            // A small top-up or unit error such as the legacy 11 mL default can
            // still be logged, but should not seed a full-entry shortcut.
            return $0.amountML.isFinite && (20.0...350.0).contains($0.amountML)
        }
        let candidateIDs = Set(candidates.compactMap { $0.baby?.objectID })
        guard let owner = baby?.objectID ?? (candidateIDs.count == 1 ? candidateIDs.first : nil),
              let latest = candidates.filter({ $0.baby?.objectID == owner })
                  .max(by: { ($0.startDate ?? .distantPast) < ($1.startDate ?? .distantPast) })
        else { return 60 }
        return (latest.amountML / 30).rounded(.toNearestOrAwayFromZero) * 30
    }

    public static func formulaAmountShortcuts(startingAt startML: Double) -> [Double] {
        (0..<4).map { startML + Double($0) * 30 }
    }
}
