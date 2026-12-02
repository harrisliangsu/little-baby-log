import CoreData
import Foundation

/// Categories are disjoint. Do not let an unrecognized legacy kind fall back to "sleep".
/// Diaper entries and their automatically linked diaper changes belong to the same category.
public enum RecordClearGroup: Hashable, Sendable {
    case kind(EventKind), expressedMilk, otherBottle, unrecognized

    public static let displayOrder: [RecordClearGroup] = EventKind.allCases.flatMap { kind -> [RecordClearGroup] in
        kind == .bottle ? [.kind(kind), .expressedMilk, .otherBottle] : [.kind(kind)]
    } + [.unrecognized]

    fileprivate init(event: LogEvent) {
        guard let raw = event.kindRaw, let kind = EventKind(rawValue: raw) else {
            self = .unrecognized
            return
        }
        if kind == .bottle {
            switch event.bottleContentRaw {
            case BottleContent.breastMilk.rawValue: self = .expressedMilk
            case BottleContent.formula.rawValue, nil: self = .kind(.bottle) // legacy default
            default: self = .otherBottle
            }
        } else {
            self = .kind(kind)
        }
    }
}

public struct RecordClearPreview {
    public let babyID: NSManagedObjectID
    public let babyName: String
    // Stable store identities, not imported UUIDs; identical counts are not adequate protection.
    fileprivate let rows: [RecordClearGroup: Set<NSManagedObjectID>]
    public var groups: [RecordClearGroup] { RecordClearGroup.displayOrder.filter { count($0) > 0 } }
    public func count(_ group: RecordClearGroup) -> Int { rows[group]?.count ?? 0 }
    public var total: Int { rows.values.reduce(0) { $0 + $1.count } }
}

public enum RecordClear {
    public enum Failure: Error { case stalePreview, invalidSelection, unavailable }

    public static func preview(babyID: NSManagedObjectID, in store: PersistenceController) async throws -> RecordClearPreview {
        // The clear flow is for the local store only. Never silently propagate a bulk deletion to a shared/synced store.
        guard !store.isCloudSyncEnabled, !babyID.isTemporaryID else { throw Failure.unavailable }
        let reader = store.container.newBackgroundContext()
        return try await reader.perform {
            let baby = try reader.savedRecord(babyID, as: Baby.self)
            let events = try reader.fetch(request(for: baby))
            return RecordClearPreview(babyID: babyID, babyName: baby.displayName, rows: snapshot(events))
        }
    }

    public enum Scope {
        case all
        case groups(Set<RecordClearGroup>)

        fileprivate func includes(_ group: RecordClearGroup) -> Bool {
            switch self {
            case .all: return true
            case .groups(let selected): return selected.contains(group)
            }
        }
    }

    /// Re-read and compare in a single private context. A changed selection must be previewed again;
    /// newly inserted rows after that comparison are never in the delete set. No view-context edits are saved.
    @discardableResult
    public static func apply(_ preview: RecordClearPreview, scope: Scope, in store: PersistenceController) async throws -> Int {
        guard !store.isCloudSyncEnabled else { throw Failure.unavailable }
        let expected = preview.rows.filter { scope.includes($0.key) }
        guard !expected.isEmpty else { throw Failure.invalidSelection }
        let writer = store.container.newBackgroundContext()
        writer.name = "clearSelectedRecords"
        writer.mergePolicy = NSErrorMergePolicy
        return try await writer.perform {
            let baby = try writer.savedRecord(preview.babyID, as: Baby.self)
            let selected = try writer.fetch(request(for: baby)).filter { scope.includes(RecordClearGroup(event: $0)) }
            guard snapshot(selected) == expected else { throw Failure.stalePreview }
            try Task.checkCancellation()
            for event in selected { writer.delete(event) }
            try writer.save()
            return selected.count
        }
    }

    private static func request(for baby: Baby) -> NSFetchRequest<LogEvent> {
        let request = LogEvent.fetchRequest()
        request.predicate = NSPredicate(format: "baby == %@", baby)
        request.fetchBatchSize = 200
        return request
    }

    private static func snapshot(_ events: [LogEvent]) -> [RecordClearGroup: Set<NSManagedObjectID>] {
        var rows = [RecordClearGroup: Set<NSManagedObjectID>]()
        for event in events { rows[RecordClearGroup(event: event), default: []].insert(event.objectID) }
        return rows
    }
}
