import CoreData
import os
import BabyLogKit

/// The app-side bodies of the widget / Live Activity intents (`Shared/ActionIntents.swift`).
/// Runs in the app's process, against the app's own Core Data (and CloudKit) container.
@MainActor
enum AppIntentActions {
    private static let log = Logger(subsystem: "app.littlebabylog", category: "intents")

    static func nursing(babyID: String, side: BreastSide?) async throws {
        try await run("nursing", babyID) { id, context in
            WidgetActions.nursing(babyID: id, side: side, in: context)
        }
    }

    static func finishNursing(babyID: String, eventID: String?) async throws {
        try await run("finishNursing", babyID) { id, context in
            guard let event = eventID.flatMap(UUID.init(uuidString:)) else { return false }
            return WidgetActions.finishNursing(babyID: id, expectedEventID: event, in: context)
        }
    }

    static func setSleep(babyID: String, startsSleep: Bool, eventID: String?) async throws {
        try await run("setSleep", babyID) { id, context in
            if startsSleep { return WidgetActions.startSleep(babyID: id, in: context) }
            guard let event = eventID.flatMap(UUID.init(uuidString:)) else { return false }
            return WidgetActions.finishSleep(babyID: id, expectedEventID: event, in: context)
        }
    }

    static func logDiaper(babyID: String, kind: DiaperKind) async throws {
        try await run("logDiaper", babyID) { id, context in
            WidgetActions.logDiaper(babyID: id, kind: kind, in: context)
        }
    }

    /// Applies the action, saves, then brings the snapshot, widget timelines, and Live Activities up to
    /// date *before* returning, because iOS may suspend the process as soon as `perform()` finishes.
    private static func run(
        _ name: String,
        _ babyID: String,
        _ action: (UUID, NSManagedObjectContext) -> Bool
    ) async throws {
        let token = BackgroundTaskToken.begin(name: "intent-\(name)")
        defer { token.end() }
        let persistence = PersistenceController.shared
        guard persistence.loadError == nil, let id = UUID(uuidString: babyID) else {
            log.error("\(name, privacy: .public): store unavailable or bad baby id")
            throw IsolatedWriteError.storeUnavailable
        }
        let changed = try persistence.viewContext.performIsolatedWrite { writer in
            let request = Baby.fetchRequest()
            request.predicate = NSPredicate(format: "uuid == %@", id as CVarArg)
            request.fetchLimit = 1
            guard let baby = try writer.fetch(request).first, persistence.canEdit(baby) else { return false }
            return action(id, writer)
        }
        if !changed {
            log.notice("\(name, privacy: .public): no matching state change")
        }
        await AppServices.syncNow(.intent)
    }
}
