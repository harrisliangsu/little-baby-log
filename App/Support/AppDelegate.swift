import UIKit
import CloudKit
import UserNotifications
import os
import BabyLogKit

final class AppDelegate: NSObject, UIApplicationDelegate, UNUserNotificationCenterDelegate {
    func application(
        _ application: UIApplication,
        didFinishLaunchingWithOptions launchOptions: [UIApplication.LaunchOptionsKey: Any]? = nil
    ) -> Bool {
        // The delegate must be in place before launch finishes, or a tap that launched the app is lost.
        let center = UNUserNotificationCenter.current()
        center.delegate = self
        ReminderScheduler.shared.registerCategories()
        return true
    }

    // MARK: Notifications

    /// A reminder arriving while the app is open still shows as a banner.
    nonisolated func userNotificationCenter(
        _ center: UNUserNotificationCenter,
        willPresent notification: UNNotification
    ) async -> UNNotificationPresentationOptions {
        [.banner, .list, .sound]
    }

    /// A tap on the notification opens Today; the buttons act without opening the UI.
    nonisolated func userNotificationCenter(
        _ center: UNUserNotificationCenter,
        didReceive response: UNNotificationResponse,
        withCompletionHandler completionHandler: @escaping @Sendable () -> Void
    ) {
        let payload = ReminderResponse(response)
        // The system can call this delegate off-main. Acknowledge on the
        // main actor: the async Obj-C bridge returned off-main on cold open,
        // and UIKit's snapshot/state-restoration completion asserted.
        Task { @MainActor in
            defer { completionHandler() }
            await ReminderResponder.handle(payload)
        }
    }

    func application(
        _ application: UIApplication,
        configurationForConnecting connectingSceneSession: UISceneSession,
        options: UIScene.ConnectionOptions
    ) -> UISceneConfiguration {
        let configuration = UISceneConfiguration(name: nil, sessionRole: connectingSceneSession.role)
        configuration.delegateClass = SceneDelegate.self
        return configuration
    }
}

final class SceneDelegate: NSObject, UIWindowSceneDelegate {
    private static let log = Logger(subsystem: "app.littlebabylog", category: "sharing")

    /// Cold foreground entry can deliver the notification to the connecting scene before SwiftUI mounts.
    func scene(
        _ scene: UIScene,
        willConnectTo session: UISceneSession,
        options connectionOptions: UIScene.ConnectionOptions
    ) {
        if let response = connectionOptions.notificationResponse {
            let payload = ReminderResponse(response)
            // Background actions remain exclusively the notification delegate's responsibility.
            if payload.action == .open || payload.action == .openLog {
                Task { @MainActor in await ReminderResponder.handle(payload) }
            }
        }
        if let metadata = connectionOptions.cloudKitShareMetadata {
            accept(metadata)
        }
    }

    /// Invitation opened while the app is running.
    func windowScene(
        _ windowScene: UIWindowScene,
        userDidAcceptCloudKitShareWith cloudKitShareMetadata: CKShare.Metadata
    ) {
        accept(cloudKitShareMetadata)
    }

    private func accept(_ metadata: CKShare.Metadata) {
        Task { @MainActor in
            do {
                try await PersistenceController.shared.acceptShareInvitations(from: [metadata])
                CloudSyncStatus.shared.refreshAccount()
            } catch {
                Self.log.error("Could not accept share: \(error.localizedDescription, privacy: .public)")
                ShareAcceptanceRouter.report(error)
            }
        }
    }
}

/// Parks CloudKit share acceptance failures so `RootView` can present an alert even on cold launch.
@MainActor
enum ShareAcceptanceRouter {
    static let didFail = Notification.Name("LittleBabyLogShareAcceptanceFailed")
    private(set) static var pendingProblem: CloudSyncProblem?

    static func report(_ error: Error) {
        pendingProblem = CloudSyncProblem.classify(error)
        NotificationCenter.default.post(name: didFail, object: nil)
    }

    static func take() -> CloudSyncProblem? {
        defer { pendingProblem = nil }
        return pendingProblem
    }
}
