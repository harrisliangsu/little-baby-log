#if DEBUG
import CoreData
import SwiftUI
import BabyLogKit

/// Initializes only a temporary private store using the app model.
/// Run exclusively with a development provisioning profile. This never deploys Production.
@MainActor
enum CloudKitDevelopmentSchema {
    private static let arguments = ProcessInfo.processInfo.arguments
    static let isRequested = arguments.contains("-lbl-init-cloudkit-schema")

    private static var operation: Task<String, Never>?

    static func initialize() async -> String {
        if let operation { return await operation.value }
        guard let identifier = AppConfig.cloudKitContainerIdentifier else {
            return report("LBL: Development CloudKit schema initialization failed: no configured container")
        }
        let dryRun = arguments.contains("-lbl-cloudkit-schema-dry-run")
        let task = Task.detached(priority: .utility) {
            run(containerIdentifier: identifier, dryRun: dryRun)
        }
        operation = task
        return await task.value
    }

    nonisolated private static func run(containerIdentifier: String, dryRun: Bool) -> String {
        let directory = FileManager.default.temporaryDirectory
            .appendingPathComponent("lbl-cloudkit-schema-\(UUID().uuidString)", isDirectory: true)
        let cloud = NSPersistentCloudKitContainer(name: "LittleBabyLogSchema", managedObjectModel: BabyLogModel.model)
        defer {
            for store in cloud.persistentStoreCoordinator.persistentStores {
                try? cloud.persistentStoreCoordinator.remove(store)
            }
            try? FileManager.default.removeItem(at: directory)
        }
        do {
            try FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true)
        } catch {
            return report("LBL: Development CloudKit schema initialization failed: \(error.localizedDescription)")
        }

        let description = NSPersistentStoreDescription(url: directory.appendingPathComponent("schema.sqlite"))
        description.shouldAddStoreAsynchronously = false
        description.setOption(true as NSNumber, forKey: NSPersistentHistoryTrackingKey)
        let options = NSPersistentCloudKitContainerOptions(containerIdentifier: containerIdentifier)
        options.databaseScope = .private
        description.cloudKitContainerOptions = options
        cloud.persistentStoreDescriptions = [description]

        var loadError: Error?
        cloud.loadPersistentStores { _, error in loadError = error }
        guard loadError == nil, cloud.persistentStoreCoordinator.persistentStores.count == 1 else {
            return report("LBL: Development CloudKit schema initialization failed: \(loadError?.localizedDescription ?? "temporary store did not open")")
        }

        print("LBL: Development CloudKit schema init started container=\(containerIdentifier), dryRun=\(dryRun)")
        do {
            try cloud.initializeCloudKitSchema(options: dryRun ? [.dryRun] : [])
            return report(dryRun
                          ? "LBL: Development CloudKit schema dry run returned (no schema written)"
                          : "LBL: Development CloudKit schema initialization returned")
        } catch {
            return report("LBL: Development CloudKit schema initialization failed: \(error.localizedDescription)")
        }
    }

    nonisolated private static func report(_ message: String) -> String {
        print(message)
        return message
    }
}

struct CloudKitDevelopmentSchemaView: View {
    @State private var status: String?

    var body: some View {
        VStack(spacing: 16) {
            Text("CloudKit Development Schema")
                .font(.headline)
            if let status {
                Text(status)
                    .textSelection(.enabled)
            } else {
                ProgressView()
            }
        }
        .padding()
        .task {
            guard status == nil else { return }
            status = await CloudKitDevelopmentSchema.initialize()
        }
    }
}
#endif
