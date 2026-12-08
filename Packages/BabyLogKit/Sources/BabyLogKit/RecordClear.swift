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

    /// Rebuilds the local `private.sqlite` store containing only surviving rows, stripped of CloudKit
    /// mirroring metadata (`ANSCK*`) and persistent delete history. Must be called only while the store
    /// is closed by `PersistenceController.closeStores()`.
    public static func rebuildCleanLocalStore(at storeURL: URL) throws {
        let fileManager = FileManager.default
        guard fileManager.fileExists(atPath: storeURL.path) else { return }

        let model = BabyLogModel.model
        let directory = storeURL.deletingLastPathComponent()
        let staging = directory.appendingPathComponent(".rebuilding-\(UUID().uuidString)", isDirectory: true)
        try fileManager.createDirectory(at: staging, withIntermediateDirectories: true)
        defer { try? fileManager.removeItem(at: staging) }
        let stagedURL = staging.appendingPathComponent(storeURL.lastPathComponent)

        let sourceOptions: [AnyHashable: Any] = [
            NSMigratePersistentStoresAutomaticallyOption: true,
            NSInferMappingModelAutomaticallyOption: true,
            NSPersistentHistoryTrackingKey: true,
        ]
        // Plain local SQLite with no history tracking and no CloudKit options: guaranteed clean slate.
        let cleanOptions: [AnyHashable: Any] = [
            NSMigratePersistentStoresAutomaticallyOption: true,
            NSInferMappingModelAutomaticallyOption: true,
        ]

        let sourceCoordinator = NSPersistentStoreCoordinator(managedObjectModel: model)
        let sourceStore = try sourceCoordinator.addPersistentStore(type: .sqlite, at: storeURL, options: sourceOptions)
        let sourceContext = NSManagedObjectContext(.privateQueue)
        sourceContext.persistentStoreCoordinator = sourceCoordinator

        let targetCoordinator = NSPersistentStoreCoordinator(managedObjectModel: model)
        let targetStore = try targetCoordinator.addPersistentStore(type: .sqlite, at: stagedURL, options: cleanOptions)
        let targetContext = NSManagedObjectContext(.privateQueue)
        targetContext.persistentStoreCoordinator = targetCoordinator

        var expectedBabies = 0
        var expectedEvents = 0
        var copyError: Error?

        sourceContext.performAndWait {
            do {
                let babies = try sourceContext.fetch(Baby.fetchRequest())
                let allEvents = try sourceContext.fetch(LogEvent.fetchRequest())
                expectedBabies = babies.count
                expectedEvents = allEvents.count

                let babyAttrNames: [String] = model.entitiesByName["Baby"].map { Array($0.attributesByName.keys) } ?? []
                let eventAttrNames: [String] = model.entitiesByName["LogEvent"].map { Array($0.attributesByName.keys) } ?? []

                let babySnapshots: [(NSManagedObjectID, [String: Any])] = babies.map { baby in
                    var values: [String: Any] = [:]
                    for key in babyAttrNames {
                        if let val = baby.value(forKey: key) { values[key] = val }
                    }
                    return (baby.objectID, values)
                }
                let eventSnapshots: [(NSManagedObjectID?, [String: Any])] = allEvents.map { event in
                    var values: [String: Any] = [:]
                    for key in eventAttrNames {
                        if let val = event.value(forKey: key) { values[key] = val }
                    }
                    return (event.baby?.objectID, values)
                }

                targetContext.performAndWait {
                    do {
                        var clonedBabies: [NSManagedObjectID: Baby] = [:]
                        for (oldID, values) in babySnapshots {
                            let clone = Baby(context: targetContext)
                            for (key, val) in values { clone.setValue(val, forKey: key) }
                            clonedBabies[oldID] = clone
                        }
                        for (ownerOldID, values) in eventSnapshots {
                            let clone = LogEvent(context: targetContext)
                            for (key, val) in values { clone.setValue(val, forKey: key) }
                            if let ownerOldID { clone.baby = clonedBabies[ownerOldID] }
                        }
                        if targetContext.hasChanges { try targetContext.save() }
                    } catch {
                        copyError = error
                    }
                }
            } catch {
                copyError = error
            }
        }

        try? sourceCoordinator.remove(sourceStore)
        try? targetCoordinator.remove(targetStore)
        if let copyError { throw copyError }

        // Verify row counts on the fresh clean store before touching the live file.
        let verifyCoordinator = NSPersistentStoreCoordinator(managedObjectModel: model)
        let verifyStore = try verifyCoordinator.addPersistentStore(type: .sqlite, at: stagedURL, options: cleanOptions)
        let verifyContext = NSManagedObjectContext(.privateQueue)
        verifyContext.persistentStoreCoordinator = verifyCoordinator
        var verified = false
        var verifyError: Error?
        verifyContext.performAndWait {
            do {
                let b = try verifyContext.count(for: Baby.fetchRequest())
                let e = try verifyContext.count(for: LogEvent.fetchRequest())
                verified = (b == expectedBabies && e == expectedEvents)
            } catch {
                verifyError = error
            }
        }
        try? verifyCoordinator.remove(verifyStore)
        if let verifyError { throw verifyError }
        guard verified else { throw Failure.unavailable }

        let replaceCoordinator = NSPersistentStoreCoordinator(managedObjectModel: model)
        try replaceCoordinator.replacePersistentStore(
            at: storeURL,
            destinationOptions: cleanOptions,
            withPersistentStoreFrom: stagedURL,
            sourceOptions: cleanOptions,
            type: .sqlite
        )
    }
}
