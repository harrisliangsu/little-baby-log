import CoreData
import Foundation

public struct ImportCommitResult: Equatable, Sendable {
    public var batchID: UUID
    public var inserted: Int
    public var skipped: Int
}

public struct ImportUndoResult: Equatable, Sendable {
    public var deleted: Int
    public var keptBecauseEdited: Int
}

public enum ImportMergeError: Error, Equatable { case previewChanged }

public enum ImportCommit {
    // Two windows must not both confirm the same snapshot before either one saves.
    private static let mergeLock = NSLock()

    /// Read-only snapshot. Scope the fetch to the babies the current file can match.
    public static func knownEvents(for targetIDs: Set<UUID>, in context: NSManagedObjectContext) throws -> [KnownEvent] {
        guard !targetIDs.isEmpty else { return [] }
        let request = LogEvent.fetchRequest()
        request.predicate = NSPredicate(format: "baby.uuid IN %@", targetIDs.map { $0 as NSUUID } as NSArray)
        request.fetchBatchSize = 300
        return try context.fetch(request).compactMap { event in
            guard let babyID = event.baby?.uuid, let start = event.startDate else { return nil }
            var known = KnownEvent(
                babyID: babyID, externalID: event.externalID, kind: event.kind, start: start,
                amountML: event.amountML, bottleContent: event.bottleContent, diaper: event.diaperKind,
                food: event.foodName ?? "", medicine: event.medicineName ?? "", dose: event.dose ?? "",
                end: event.endDate, leftSeconds: event.leftSeconds, rightSeconds: event.rightSeconds,
                pumpedLeftML: event.leftML, pumpedRightML: event.rightML, weightKg: event.weightKg,
                lengthCm: event.lengthCm, headCm: event.headCm, notes: event.notes ?? "",
                temperatureC: event.temperatureC, activityName: event.activityName
            )
            known.nativeRecordID = event.uuid.map(CSVExporter.recordID)
            return known
        }
    }

    /// Inserts the planned rows in one save. A failed save discards only this batch.
    /// Does not update or delete rows that were already there.
    public static func apply(
        file: ImportFile,
        plan: [PlannedImport],
        babies: [UUID: Baby],
        in context: NSManagedObjectContext,
        assign: [String: UUID] = [:],
        includeCandidates: Set<Int> = [],
        now: Date = Date()
    ) throws -> ImportCommitResult {
        let batchID = UUID()
        guard file.fileProblems.isEmpty else {
            return ImportCommitResult(batchID: batchID, inserted: 0, skipped: plan.count)
        }
        let babyObjectIDs = babies.mapValues(\.objectID)
        mergeLock.lock()
        defer { mergeLock.unlock() }
        return try context.performIsolatedWrite { writer in
            let profiles = try writer.fetch(Baby.fetchRequest()).compactMap { baby in
                baby.uuid.map { KnownBaby(id: $0, name: baby.displayName) }
            }
            let targets = Set(plan.compactMap(\.babyID))
            let known = try knownEvents(for: targets, in: writer)
            let fresh = StandardImporter.plan(file: file, babies: profiles, events: known,
                                              assign: assign, includeCandidates: includeCandidates)
            // Never silently broaden the operation, change its target, or trust a stale approval.
            guard fresh == plan, targets.isSubset(of: Set(babyObjectIDs.keys)) else {
                throw ImportMergeError.previewChanged
            }
            return try apply(file: file, plan: fresh, babyObjectIDs: babyObjectIDs, in: writer, now: now, batchID: batchID)
        }
    }

    private static func apply(
        file: ImportFile,
        plan: [PlannedImport],
        babyObjectIDs: [UUID: NSManagedObjectID],
        in context: NSManagedObjectContext,
        now: Date,
        batchID: UUID
    ) throws -> ImportCommitResult {
        var inserted = 0
        var skipped = 0
        let rowsByLine = Dictionary(file.rows.map { ($0.line, $0) }, uniquingKeysWith: { first, _ in first })
        var babies: [UUID: Baby] = [:]
        for item in plan {
            guard item.action == .insert, let babyID = item.babyID, let objectID = babyObjectIDs[babyID],
                  let row = rowsByLine[item.line], !row.hold, !row.blocksImport, row.field.hasSafeMeasurements,
                  let kind = row.field.kind, let start = row.field.start else {
                skipped += 1
                continue
            }
            if kind == .diaper, row.field.diaper == nil {
                skipped += 1
                continue
            }
            if let end = row.field.end, end < start {
                skipped += 1
                continue
            }
            let baby: Baby
            if let cached = babies[babyID] {
                baby = cached
            } else {
                baby = try context.savedRecord(objectID, as: Baby.self)
                babies[babyID] = baby
            }
            let event = LogEvent.create(kind: kind, for: baby, start: start, in: context)
            var draft = EventDraft(kind: kind, now: start)
            draft.startDate = start
            draft.endDate = row.field.end
            draft.notes = row.field.notes
            draft.leftSeconds = row.field.leftSeconds
            draft.rightSeconds = row.field.rightSeconds
            let isBljdUnknownSideBreast = kind == .breastfeed
                && row.field.externalId?.hasPrefix("bljd:") == true
                && row.field.leftSeconds + row.field.rightSeconds == 0
            if kind == .breastfeed, !isBljdUnknownSideBreast,
               row.field.leftSeconds + row.field.rightSeconds == 0,
               let end = row.field.end {
                draft.rightSeconds = max(0, end.timeIntervalSince(start))
            }
            draft.amountML = row.field.amountML ?? 0
            draft.bottleContent = row.field.bottleContent ?? .formula
            draft.foodName = row.field.food
            draft.solids = row.field.solidsDetail ?? .empty
            draft.diaperKind = row.field.diaper ?? .wet
            draft.stoolDetail = row.field.stoolDetail ?? .empty
            draft.leftML = row.field.pumpedLeftML
            draft.rightML = row.field.pumpedRightML
            draft.weightKg = row.field.weightKg
            draft.lengthCm = row.field.lengthCm
            draft.headCm = row.field.headCm
            draft.medicineName = row.field.medicine
            draft.dose = row.field.dose
            draft.temperatureC = row.field.temperatureC
            draft.activityName = row.field.activityName
            draft.vaccineDoseID = row.field.vaccineDoseID
            if kind == .pump {
                draft.pumpDuration = max(0, (row.field.end ?? start).timeIntervalSince(start))
            }
            draft.apply(to: event, now: now)
            let isHistorical = start < now.addingTimeInterval(-24 * 3600)
            if kind == .sleep || kind == .pump {
                event.endDate = row.field.end ?? (kind.isTimerBased && isHistorical ? start : nil)
            } else if kind == .breastfeed {
                if isBljdUnknownSideBreast, let end = row.field.end {
                    event.leftSeconds = 0
                    event.rightSeconds = 0
                    event.endDate = end
                } else if row.field.end == nil {
                    // Running/paused nursing still stores already banked time per side.
                    event.leftSeconds = draft.leftSeconds
                    event.rightSeconds = draft.rightSeconds
                    if isHistorical {
                        event.endDate = start.addingTimeInterval(draft.leftSeconds + draft.rightSeconds)
                    }
                }
            } else if kind.isTimerBased, row.field.end == nil, isHistorical {
                event.endDate = start
            }
            event.importBatchID = batchID
            event.externalID = row.field.externalId
            event.createdAt = now
            event.modifiedAt = now
            inserted += 1
        }
        return ImportCommitResult(batchID: batchID, inserted: inserted, skipped: skipped)
    }

    /// Deletes unedited rows from this batch. Edited rows and every other record stay.
    public static func undo(batchID: UUID, in context: NSManagedObjectContext) throws -> ImportUndoResult {
        try context.performIsolatedWrite { writer in
            let request = LogEvent.fetchRequest()
            request.predicate = NSPredicate(format: "importBatchID == %@", batchID as NSUUID)
            let events = try writer.fetch(request)
            var deleted = 0
            var kept = 0
            for event in events {
                if event.modifiedAt == event.createdAt {
                    writer.delete(event)
                    deleted += 1
                } else {
                    kept += 1
                }
            }
            return ImportUndoResult(deleted: deleted, keptBecauseEdited: kept)
        }
    }
}
