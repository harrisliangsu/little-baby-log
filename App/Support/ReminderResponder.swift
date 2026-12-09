import CoreData
import Foundation
import UIKit
import UserNotifications
import os
import BabyLogKit

/// What a tapped notification (or one of its buttons) carries, as plain Sendable values.
struct ReminderResponse: Sendable {
    enum Action: Equatable, Sendable {
        case open, startLeft, startRight, snooze, done, openLog, other
    }

    struct Delivery: Hashable, Sendable {
        var requestID: String
        var deliveredAt: Date
        var actionID: String
    }
    var delivery: Delivery
    var action: Action
    var title: String
    var body: String
    var categoryIdentifier: String
    var userInfo: [String: String]

    init(_ response: UNNotificationResponse) {
        let notification = response.notification
        let content = notification.request.content
        delivery = Delivery(requestID: notification.request.identifier, deliveredAt: notification.date,
                            actionID: response.actionIdentifier)
        switch response.actionIdentifier {
        case UNNotificationDefaultActionIdentifier: action = .open
        case ReminderCategory.startLeft: action = .startLeft
        case ReminderCategory.startRight: action = .startRight
        case ReminderCategory.snooze: action = .snooze
        case ReminderCategory.done: action = .done
        case ReminderCategory.openLog: action = .openLog
        default: action = .other
        }
        title = content.title
        body = content.body
        categoryIdentifier = content.categoryIdentifier
        userInfo = ReminderScheduler.stringInfo(content.userInfo)
    }
}

/// A `littlebabylog://` link waiting for the UI, for when a notification tap launches the app: the link can be
/// produced before the root view exists, so it is parked here and announced with a notification.
@MainActor
enum DeepLinkRouter {
    static let didReceiveLink = Notification.Name("LittleBabyLogDeepLink")
    private(set) static var pending: DeepLink?

    static func open(_ link: DeepLink) {
        pending = link
        NotificationCenter.default.post(name: didReceiveLink, object: nil)
    }

    static func take() -> DeepLink? {
        defer { pending = nil }
        return pending
    }
}

/// Runs a reminder's notification actions. Start and Snooze do their work without opening the app, using the same
/// `WidgetActions` and store the widgets use, then save so sync, the Live Activity, and the widget snapshot update.
@MainActor
enum ReminderResponder {
    private static let log = Logger(subsystem: "app.littlebabylog", category: "reminders")

    private static var recentForegroundDeliveries: [ReminderResponse.Delivery] = []

    static func handle(_ response: ReminderResponse) async {
        if response.action == .open || response.action == .openLog {
            // A cold foreground tap can be delivered through BOTH the scene and the notification
            // delegate. Identify the delivered occurrence (not just its repeating request ID).
            guard !recentForegroundDeliveries.contains(response.delivery) else { return }
            recentForegroundDeliveries.append(response.delivery)
            if recentForegroundDeliveries.count > 16 { recentForegroundDeliveries.removeFirst() }
            let link = ReminderTapRouting.destination(info: response.userInfo, openRecord: response.action == .openLog)
            #if DEBUG && targetEnvironment(simulator)
            switch link {
            case .timeline: log.notice("Foreground reminder routed to a timeline")
            case .start: log.notice("Foreground reminder routed to a record draft")
            default: log.notice("Foreground reminder routed to Today without a scoped destination")
            }
            #endif
            DeepLinkRouter.open(link)
            return
        }
        guard response.action != .other else { return }
        // A cold launch for a notification action can reach us before the app's own startup has run.
        AppServices.start()
        let babyID = response.userInfo[ReminderUserInfoKey.babyID].flatMap(UUID.init(uuidString:))

        switch response.action {
        case .open, .openLog:
            break
        case .done:
            await acknowledge(response)
        case .startLeft:
            await startNursing(.left, babyID: babyID)
        case .startRight:
            await startNursing(.right, babyID: babyID)
        case .snooze:
            await snooze(response)
        case .other:
            break
        }
    }

    private static func startNursing(_ side: BreastSide, babyID: UUID?) async {
        guard let babyID else { return }
        let persistence = PersistenceController.shared
        guard persistence.loadError == nil else { return }
        do {
            try persistence.viewContext.performIsolatedWrite { writer in
                let request = Baby.fetchRequest()
                request.predicate = NSPredicate(format: "uuid == %@", babyID as CVarArg)
                request.fetchLimit = 1
                guard let baby = try writer.fetch(request).first, persistence.canEdit(baby) else { return }
                // Start means start: if this side is already running, don't pause it.
                let running = try writer.fetch(LogEvent.requestRunning(baby: baby)).first { $0.kind == .breastfeed }
                guard running?.activeSide != side else { return }
                WidgetActions.nursing(babyID: babyID, side: side, in: writer)
            }
        } catch {
            log.error("Couldn't save the notification action: \(error.localizedDescription, privacy: .private)")
            return
        }
        await AppServices.syncNow(.intent)
        keepAliveForSync()
    }

    /// Marks the rule done on this device so the next fire is recomputed. Does not invent a log entry.
    private static func acknowledge(_ response: ReminderResponse) async {
        guard let babyID = response.userInfo[ReminderUserInfoKey.babyID].flatMap(UUID.init(uuidString:)),
              let ruleID = response.userInfo[ReminderUserInfoKey.ruleID].flatMap(UUID.init(uuidString:)) else { return }
        let store = ReminderSettingsStore()
        var settings = store.settings(for: babyID)
        guard let index = settings.rules.firstIndex(where: { $0.id == ruleID }) else { return }
        settings.rules[index].acknowledgedAt = Date()
        store.save(settings, for: babyID)
        UNUserNotificationCenter.current().removePendingNotificationRequests(
            withIdentifiers: [ReminderIdentifier.snooze(babyID: babyID, ruleID: ruleID)]
        )
        await ReminderScheduler.shared.refresh()
        WidgetSnapshotWriter.shared.refresh()
    }

    private static func snooze(_ response: ReminderResponse) async {
        guard let request = ReminderPlanner.snooze(
            title: response.title,
            body: response.body,
            categoryIdentifier: response.categoryIdentifier.isEmpty ? nil : response.categoryIdentifier,
            urgency: .timeSensitive,
            userInfo: response.userInfo,
            now: Date(),
            language: L10n.resolved
        ) else { return }
        await ReminderScheduler.shared.schedule(request)
    }

    /// iOS may suspend a background-launched app right after the handler returns; give CloudKit a few seconds to
    /// export the change so a partner sees the timer start.
    private static func keepAliveForSync() {
        guard PersistenceController.shared.isCloudSyncEnabled else { return }
        let token = BackgroundTaskToken.begin(name: "reminder-action-sync")
        guard token.isValid else { return }
        Task { @MainActor in
            try? await Task.sleep(for: .seconds(8))
            token.end()
        }
    }
}
