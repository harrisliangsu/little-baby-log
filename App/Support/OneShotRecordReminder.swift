import Foundation
import SwiftUI
import UserNotifications
import BabyLogKit
#if canImport(AlarmKit)
import AlarmKit
#endif

/// Separate identifiers keep ad hoc record reminders out of recurring-reminder cleanup.
@MainActor
enum OneShotRecordReminder {
    static let identifierPrefix = "lbl.recordReminder."

    enum Failure: Error, Equatable {
        case invalidDelay
        case notificationPermission
        case alarmPermission
        case alarmUnavailable
    }

    static var supportsSystemAlarm: Bool {
        #if canImport(AlarmKit)
        if #available(iOS 26.0, *) { return true }
        #endif
        return false
    }

    static func schedule(
        id: UUID, title: String, delay: RecordReminderDelay, systemAlarm: Bool,
        babyID: UUID?, card: HomeCard?, language: ResolvedLanguage
    ) async throws {
        guard let interval = delay.interval else { throw Failure.invalidDelay }
        if systemAlarm {
            #if canImport(AlarmKit)
            if #available(iOS 26.0, *) {
                try await scheduleAlarm(id: id, title: title, interval: interval, language: language)
                return
            }
            #endif
            throw Failure.alarmUnavailable
        }

        guard await ReminderScheduler.shared.requestPermissionIfNeeded() == .granted else {
            throw Failure.notificationPermission
        }
        try Task.checkCancellation()
        let content = UNMutableNotificationContent()
        content.title = title
        content.sound = .default
        var route: [String: String] = [:]
        if let babyID { route[ReminderUserInfoKey.babyID] = babyID.uuidString }
        if let card { route[ReminderUserInfoKey.card] = card.rawValue }
        content.userInfo = route
        let trigger = UNTimeIntervalNotificationTrigger(timeInterval: interval, repeats: false)
        let request = UNNotificationRequest(identifier: identifierPrefix + id.uuidString, content: content, trigger: trigger)
        try await UNUserNotificationCenter.current().add(request)
    }

    #if canImport(AlarmKit)
    @available(iOS 26.0, *)
    private struct RecordAlarmMetadata: AlarmMetadata {}

    @available(iOS 26.0, *)
    private static func scheduleAlarm(
        id: UUID, title: String, interval: TimeInterval, language: ResolvedLanguage
    ) async throws {
        guard try await AlarmManager.shared.requestAuthorization() == .authorized else {
            throw Failure.alarmPermission
        }
        try Task.checkCancellation()
        let alarmTitle = LocalizedStringResource(stringLiteral: title)
        let stopTitle: LocalizedStringResource = language == .zh ? "停止" : "Stop"
        let stopButton = AlarmButton(text: stopTitle, textColor: .white, systemImageName: "stop.circle")
        // Alert-only fixed schedule: unlike a countdown, this needs no custom Live Activity.
        let alert = AlarmPresentation.Alert(
            title: alarmTitle, stopButton: stopButton, secondaryButton: nil, secondaryButtonBehavior: nil
        )
        let attributes = AlarmAttributes(
            presentation: AlarmPresentation(alert: alert),
            metadata: RecordAlarmMetadata(),
            tintColor: Color.accentColor
        )
        let configuration = AlarmManager.AlarmConfiguration<RecordAlarmMetadata>.alarm(
            schedule: .fixed(Date().addingTimeInterval(interval)),
            attributes: attributes, stopIntent: nil, secondaryIntent: nil, sound: .default
        )
        _ = try await AlarmManager.shared.schedule(id: id, configuration: configuration)
    }
    #endif
}
