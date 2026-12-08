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
    private static let storageKey = "lbl.oneShotRecordReminders.v1"
    /// Keep at most 4 pending ad-hoc one-shot notifications so recurring rules stay within iOS's 64-item budget.
    private static let maxPendingNotifications = 4

    struct Item: Codable, Identifiable, Equatable, Sendable {
        var id: UUID
        var title: String
        var fireDate: Date
        var babyID: UUID?
        var cardRaw: String?
        var isSystemAlarm: Bool
    }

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

    static func upcoming(now: Date = Date()) -> [Item] {
        let active = loadLedger().filter { $0.fireDate > now }.sorted { $0.fireDate < $1.fireDate }
        saveLedger(active)
        return active
    }

    static func schedule(
        id: UUID, title: String, delay: RecordReminderDelay, systemAlarm: Bool,
        babyID: UUID?, card: HomeCard?, language: ResolvedLanguage
    ) async throws {
        guard let interval = delay.interval else { throw Failure.invalidDelay }
        let fireDate = Date().addingTimeInterval(interval)
        if systemAlarm {
            #if canImport(AlarmKit)
            if #available(iOS 26.0, *) {
                try await scheduleAlarm(id: id, title: title, fireDate: fireDate, language: language)
                record(Item(id: id, title: title, fireDate: fireDate, babyID: babyID, cardRaw: card?.rawValue, isSystemAlarm: true))
                return
            }
            #endif
            throw Failure.alarmUnavailable
        }

        guard await ReminderScheduler.shared.requestPermissionIfNeeded() == .granted else {
            throw Failure.notificationPermission
        }
        try Task.checkCancellation()
        enforceNotificationBudget(adding: id)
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
        record(Item(id: id, title: title, fireDate: fireDate, babyID: babyID, cardRaw: card?.rawValue, isSystemAlarm: false))
    }

    static func cancel(id: UUID) {
        cancel(ids: [id])
    }

    static func cancel(ids: [UUID]) {
        guard !ids.isEmpty else { return }
        let set = Set(ids)
        let identifiers = ids.map { identifierPrefix + $0.uuidString }
        UNUserNotificationCenter.current().removePendingNotificationRequests(withIdentifiers: identifiers)
        UNUserNotificationCenter.current().removeDeliveredNotifications(withIdentifiers: identifiers)
        #if canImport(AlarmKit)
        if #available(iOS 26.0, *) {
            for id in ids {
                try? AlarmManager.shared.cancel(id: id)
            }
        }
        #endif
        let remaining = loadLedger().filter { !set.contains($0.id) }
        saveLedger(remaining)
    }

    static func cancelAll(forBabyID babyID: UUID) {
        let ledger = loadLedger()
        let matching = ledger.filter { $0.babyID == babyID }.map(\.id)
        cancel(ids: matching)
        // Also sweep any legacy one-shot notifications created before the ledger existed.
        Task {
            let center = UNUserNotificationCenter.current()
            let pending = await center.pendingNotificationRequests()
            let stale = pending.filter { req in
                req.identifier.hasPrefix(identifierPrefix)
                    && (req.content.userInfo[ReminderUserInfoKey.babyID] as? String) == babyID.uuidString
            }.map(\.identifier)
            if !stale.isEmpty {
                center.removePendingNotificationRequests(withIdentifiers: stale)
            }
        }
    }

    static func pruneDeletedBabies(keeping validBabyIDs: Set<UUID>) {
        let ledger = loadLedger()
        let orphaned = ledger.filter { item in
            guard let id = item.babyID else { return false }
            return !validBabyIDs.contains(id)
        }.map(\.id)
        if !orphaned.isEmpty {
            cancel(ids: orphaned)
        }
    }

    private static func enforceNotificationBudget(adding id: UUID) {
        let now = Date()
        let current = loadLedger().filter { $0.fireDate > now && !$0.isSystemAlarm && $0.id != id }
            .sorted { $0.fireDate < $1.fireDate }
        let overflow = current.count - (maxPendingNotifications - 1)
        if overflow > 0 {
            cancel(ids: current.prefix(overflow).map(\.id))
        }
    }

    private static func record(_ item: Item) {
        let now = Date()
        var items = loadLedger().filter { $0.fireDate > now && $0.id != item.id }
        items.append(item)
        saveLedger(items)
    }

    private static func loadLedger() -> [Item] {
        guard let data = UserDefaults.standard.data(forKey: storageKey),
              let items = try? JSONDecoder().decode([Item].self, from: data) else { return [] }
        return items
    }

    private static func saveLedger(_ items: [Item]) {
        if items.isEmpty {
            UserDefaults.standard.removeObject(forKey: storageKey)
        } else if let data = try? JSONEncoder().encode(items) {
            UserDefaults.standard.set(data, forKey: storageKey)
        }
    }

    #if canImport(AlarmKit)
    @available(iOS 26.0, *)
    private struct RecordAlarmMetadata: AlarmMetadata {}

    @available(iOS 26.0, *)
    private static func scheduleAlarm(
        id: UUID, title: String, fireDate: Date, language: ResolvedLanguage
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
            schedule: .fixed(fireDate),
            attributes: attributes, stopIntent: nil, secondaryIntent: nil, sound: .default
        )
        _ = try await AlarmManager.shared.schedule(id: id, configuration: configuration)
    }
    #endif
}
