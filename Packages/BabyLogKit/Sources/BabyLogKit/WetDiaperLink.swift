import CoreData
import Foundation

/// A wet diaper save also writes one linked diaper change. Import and history replay do not call this.
public enum WetDiaperLink {
    public static let prefix = "lbl-wet-link:"

    public static func key(for wetID: UUID) -> String {
        prefix + wetID.uuidString
    }

    public static func isAutomatic(_ event: LogEvent) -> Bool {
        event.externalID?.hasPrefix(prefix) == true
    }

    public static func linked(to wetID: UUID, in context: NSManagedObjectContext) -> LogEvent? {
        let request = LogEvent.fetchRequest()
        request.predicate = NSPredicate(format: "externalID == %@", key(for: wetID))
        request.fetchLimit = 1
        return (try? context.fetch(request))?.first
    }

    /// New wet inserts one change. Editing a wet updates that change. An older wet with no link is not backfilled.
    /// A dirty or dry record does not create a wet record. Deleting the wet deletes only its linked change.
    public static func sync(event: LogEvent, isNew: Bool, in context: NSManagedObjectContext, now: Date = .now) {
        guard let wetID = event.uuid else { return }
        let existing = linked(to: wetID, in: context)
        let isWet = event.kind == .diaper && event.diaperKind == .wet
        guard isWet, let baby = event.baby else {
            if let existing { context.delete(existing) }
            return
        }
        if let existing {
            existing.kind = .diaper
            existing.diaperKind = .dry
            existing.startDate = event.startDate
            existing.baby = baby
            existing.modifiedAt = now
            return
        }
        guard isNew else { return }
        let change = LogEvent.create(kind: .diaper, for: baby, start: event.startDate ?? now, in: context)
        change.diaperKind = .dry
        change.externalID = key(for: wetID)
        change.modifiedAt = now
    }

    public static func deleteLinked(to event: LogEvent, in context: NSManagedObjectContext) {
        guard event.kind == .diaper, event.diaperKind == .wet, let id = event.uuid, let linked = linked(to: id, in: context) else { return }
        context.delete(linked)
    }

    /// Reuses the legacy link key so previously recorded wet/change pairs still work.
    static func ensureChange(for event: LogEvent, in context: NSManagedObjectContext) throws {
        guard let id = event.uuid, let baby = event.baby, let start = event.startDate else {
            throw IsolatedWriteError.recordUnavailable
        }
        guard try changes(for: id, baby: baby, in: context).isEmpty else { return }
        let change = LogEvent.create(kind: .diaper, for: baby, start: start, in: context)
        change.diaperKind = .dry
        change.externalID = key(for: id)
    }

    /// Edits keep an existing generated change in sync but never create a new one.
    /// Explicitly editing a generated change makes it independent of the source.
    public static func updateExistingChange(for event: LogEvent, in context: NSManagedObjectContext) throws {
        guard event.kind == .diaper, let id = event.uuid, let baby = event.baby else { return }
        if isAutomatic(event) { event.externalID = nil }
        for change in try changes(for: id, baby: baby, in: context) {
            if event.diaperKind == .dry {
                context.delete(change)
            } else {
                change.startDate = event.startDate
                change.modifiedAt = event.modifiedAt
            }
        }
    }

    private static func changes(for id: UUID, baby: Baby, in context: NSManagedObjectContext) throws -> [LogEvent] {
        let request = LogEvent.fetchRequest()
        request.predicate = NSPredicate(
            format: "baby == %@ AND kindRaw == %@ AND diaperKindRaw == %@ AND externalID == %@",
            baby, EventKind.diaper.rawValue, DiaperKind.dry.rawValue, key(for: id)
        )
        return try context.fetch(request)
    }

    /// Shared deletion path for all record surfaces. A primary entry and its generated
    /// change are committed together; manually logged dry diapers are not touched.
    public static func deleteRecords(_ ids: [NSManagedObjectID], in context: NSManagedObjectContext) throws {
        guard !ids.isEmpty else { return }
        try context.performIsolatedWrite { writer in
            let events = try ids.map { try writer.savedRecord($0, as: LogEvent.self) }
            for event in events where !event.isDeleted {
                if event.kind == .diaper, let id = event.uuid, let baby = event.baby {
                    for linked in try changes(for: id, baby: baby, in: writer) { writer.delete(linked) }
                }
                writer.delete(event)
            }
        }
    }
}
