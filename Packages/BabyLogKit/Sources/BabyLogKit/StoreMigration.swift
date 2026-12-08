import CoreData
import Foundation

/// One-time move of the Core Data store files from one directory to another (the app's default Application
/// Support directory → the App Group container).
public enum StoreMigration {
    /// The store files `PersistenceController` creates, in the order they're migrated.
    public static let storeFileNames = ["private.sqlite", "shared.sqlite"]

    /// For each store file that exists in `oldDirectory` but not yet in `newDirectory`: copy it over with
    /// `replacePersistentStore` (which folds in the write-ahead log), and only then delete the old files.
    ///
    /// The copy is staged in a temporary folder inside `newDirectory` and the `.sqlite` file is moved into
    /// place last, so an interrupted migration never leaves a half-written store where the app looks for it
    /// (the next launch simply starts over). Nothing in the old location is deleted unless the new copy
    /// is in place. Returns `true` if every store file that needed migrating now lives in `newDirectory`.
    @discardableResult
    public static func migrateIfNeeded(from oldDirectory: URL, to newDirectory: URL) -> Bool {
        guard oldDirectory.standardizedFileURL != newDirectory.standardizedFileURL else { return true }
        let fileManager = FileManager.default
        let pending = storeFileNames.filter { name in
            let oldURL = oldDirectory.appendingPathComponent(name)
            let newURL = newDirectory.appendingPathComponent(name)
            return fileManager.fileExists(atPath: oldURL.path) && !fileManager.fileExists(atPath: newURL.path)
        }
        guard !pending.isEmpty else { return true }
        do {
            try migrateAll(pending, from: oldDirectory, to: newDirectory)
            for name in pending {
                BabyLogLog.persistence.info("Migrated \(name, privacy: .public) to the shared container")
            }
            return true
        } catch {
            BabyLogLog.persistence.error("Store migration failed: \(error.localizedDescription, privacy: .public)")
            return false
        }
    }

    private enum MigrationError: Error, LocalizedError {
        case verificationFailed
        var errorDescription: String? { "The copied store doesn't match the original." }
    }

    /// (babies, events) in the store at `url`; opens and closes a throwaway coordinator.
    private static func entityCounts(at url: URL, options: [AnyHashable: Any]) throws -> [Int] {
        let coordinator = NSPersistentStoreCoordinator(managedObjectModel: BabyLogModel.model)
        let store = try coordinator.addPersistentStore(type: .sqlite, at: url, options: options)
        defer { try? coordinator.remove(store) }
        let context = NSManagedObjectContext(.privateQueue)
        context.persistentStoreCoordinator = coordinator
        var counts: [Int] = []
        var failure: Error?
        context.performAndWait {
            do {
                counts = [
                    try context.count(for: Baby.fetchRequest()),
                    try context.count(for: LogEvent.fetchRequest()),
                ]
            } catch {
                failure = error
            }
        }
        if let failure { throw failure }
        return counts
    }

    /// Stages and verifies every store in `names` before committing any file into `newDirectory` or
    /// deleting anything in `oldDirectory`, so a failure in `shared.sqlite` never abandons it.
    private static func migrateAll(_ names: [String], from oldDirectory: URL, to newDirectory: URL) throws {
        let fileManager = FileManager.default
        try fileManager.createDirectory(at: newDirectory, withIntermediateDirectories: true)

        let staging = newDirectory.appendingPathComponent(".migrating-\(UUID().uuidString)", isDirectory: true)
        try fileManager.createDirectory(at: staging, withIntermediateDirectories: true)
        defer { try? fileManager.removeItem(at: staging) }

        let options: [AnyHashable: Any] = [
            NSMigratePersistentStoresAutomaticallyOption: true,
            NSInferMappingModelAutomaticallyOption: true,
            NSPersistentHistoryTrackingKey: true,
            NSPersistentStoreRemoteChangeNotificationPostOptionKey: true,
        ]
        let coordinator = NSPersistentStoreCoordinator(managedObjectModel: BabyLogModel.model)

        // 1. Copy and verify every pending store inside the staging folder first.
        for name in names {
            let oldURL = oldDirectory.appendingPathComponent(name)
            let stagedURL = staging.appendingPathComponent(name)
            try coordinator.replacePersistentStore(
                at: stagedURL,
                destinationOptions: options,
                withPersistentStoreFrom: oldURL,
                sourceOptions: options,
                type: .sqlite
            )
            let expected = try entityCounts(at: oldURL, options: options)
            let actual = try entityCounts(at: stagedURL, options: options)
            guard expected == actual else { throw MigrationError.verificationFailed }
        }

        // 2. Move staged files into place, putting each main `.sqlite` file last.
        let staged = try fileManager.contentsOfDirectory(atPath: staging.path)
        let mainSet = Set(names)
        for fileName in staged.filter({ !mainSet.contains($0) }) + names.filter({ staged.contains($0) }) {
            let source = staging.appendingPathComponent(fileName)
            let destination = newDirectory.appendingPathComponent(fileName)
            if !mainSet.contains(fileName), fileManager.fileExists(atPath: destination.path) {
                try fileManager.removeItem(at: destination)
            }
            try fileManager.moveItem(at: source, to: destination)
        }

        // 3. Only after every new store exists on disk, clean up the old store files.
        for name in names {
            let newURL = newDirectory.appendingPathComponent(name)
            let oldURL = oldDirectory.appendingPathComponent(name)
            guard fileManager.fileExists(atPath: newURL.path) else { continue }
            try? coordinator.destroyPersistentStore(at: oldURL, type: .sqlite, options: options)
            for suffix in ["", "-wal", "-shm"] {
                let url = URL(fileURLWithPath: oldURL.path + suffix)
                if fileManager.fileExists(atPath: url.path) { try? fileManager.removeItem(at: url) }
            }
        }
    }
}
