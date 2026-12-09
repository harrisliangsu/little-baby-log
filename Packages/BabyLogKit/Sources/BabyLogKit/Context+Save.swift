import CoreData
import os

enum BabyLogLog {
    static let persistence = Logger(subsystem: "LittleBabyLog", category: "persistence")
}

public enum IsolatedWriteError: Error {
    case storeUnavailable
    case recordUnavailable
}

extension NSManagedObjectContext {
    /// Commit one independent operation. If it fails, the temporary context is discarded, so
    /// neither partially changed records nor unrelated edits can be picked up by another save.
    /// Capture values and permanent object IDs only; never pass managed objects between contexts.
    public func performIsolatedWrite<T>(_ write: (NSManagedObjectContext) throws -> T) throws -> T {
        guard let coordinator = persistentStoreCoordinator, !coordinator.persistentStores.isEmpty else {
            throw IsolatedWriteError.storeUnavailable
        }
        let writer = NSManagedObjectContext(concurrencyType: .privateQueueConcurrencyType)
        writer.persistentStoreCoordinator = coordinator
        writer.mergePolicy = NSMergeByPropertyObjectTrumpMergePolicy
        writer.name = "isolatedWrite"
        return try writer.performAndWait {
            let result = try write(writer)
            if writer.hasChanges { try writer.save() }
            return result
        }
    }

    /// Resolves an existing saved row in this context without carrying a managed object across queues.
    public func savedRecord<T: NSManagedObject>(_ id: NSManagedObjectID, as type: T.Type) throws -> T {
        guard !id.isTemporaryID, let record = try existingObject(with: id) as? T, !record.isDeleted else {
            throw IsolatedWriteError.recordUnavailable
        }
        return record
    }

    /// Saves when there are changes. Logs errors; never crashes and never rolls back.
    /// Returns `false` only if the save failed (`true` when saved or nothing to save).
    @discardableResult
    public func saveIfNeeded() -> Bool {
        var succeeded = true
        performAndWait {
            guard hasChanges else { return }
            do {
                try save()
            } catch {
                BabyLogLog.persistence.error("Save failed: \(error.localizedDescription, privacy: .public)")
                succeeded = false
            }
        }
        return succeeded
    }
}
