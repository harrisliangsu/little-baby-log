import Foundation
import SwiftUI
import BabyLogKit
import os
#if canImport(AlarmKit)
import AlarmKit
#endif

/// AlarmKit projection of the care-rule plan. The rules stay authoritative; the registry just remembers which
/// system alarms belong to them. Record-sheet one-shot alarms use different IDs and are never touched here.
@MainActor
enum CareRuleAlarmScheduler {
    static let registryKey = "lbl.careRuleAlarms.v1"
    private static let log = Logger(subsystem: "app.littlebabylog", category: "reminders")

    enum Permission: Equatable { case unsupported, notDetermined, denied, granted }

    static var permission: Permission {
        #if canImport(AlarmKit)
        if #available(iOS 26.0, *) {
            switch AlarmManager.shared.authorizationState {
            case .notDetermined: return .notDetermined
            case .denied: return .denied
            case .authorized: return .granted
            @unknown default: return .denied
            }
        }
        #endif
        return .unsupported
    }

    static func requestPermissionIfNeeded() async {
        #if canImport(AlarmKit)
        if #available(iOS 26.0, *), permission == .notDetermined {
            do { _ = try await AlarmManager.shared.requestAuthorization() }
            catch { log.error("Could not request alarm authorization") }
        }
        #endif
    }

    struct Result {
        var activeRuleIDs: Set<String> = []
        /// Includes alarms that might still exist after a system error. Never add a notification for these IDs.
        var suppressNotificationsFor: Set<String> = []
    }

    static func reconcile(
        _ plan: [ReminderRequest],
        language: ResolvedLanguage,
        beforeInstall: (ReminderRequest) async -> Bool
    ) async -> Result {
        #if canImport(AlarmKit)
        if #available(iOS 26.0, *) {
            return await reconcileNative(plan, language: language, beforeInstall: beforeInstall)
        }
        #endif
        return Result()
    }

    #if canImport(AlarmKit)
    private struct Spec: Codable, Equatable {
        let trigger: ReminderTrigger
        let title: String
        let stopTitle: String
    }

    private struct Entry: Codable {
        let alarmID: UUID
        var installed: Spec?
    }

    @available(iOS 26.0, *)
    private struct Metadata: AlarmMetadata {}

    @available(iOS 26.0, *)
    private static func reconcileNative(
        _ plan: [ReminderRequest],
        language: ResolvedLanguage,
        beforeInstall: (ReminderRequest) async -> Bool
    ) async -> Result {
        let defaults = UserDefaults.standard
        var registry = defaults.data(forKey: registryKey)
            .flatMap { try? JSONDecoder().decode([String: Entry].self, from: $0) } ?? [:]
        let enabled = permission == .granted
        let requested = enabled ? plan.filter(\.prefersSystemAlarm) : []
        guard !registry.isEmpty || !requested.isEmpty else { return Result() }
        let manager = AlarmManager.shared
        // If the daemon cannot confirm its state, fail closed on fallback for all previously owned IDs.
        guard let snapshot = try? manager.alarms else {
            return Result(suppressNotificationsFor: Set(registry.keys))
        }
        var liveIDs = Set(snapshot.map(\.id))
        var result = Result()
        var desired: [String: Spec] = [:]
        for request in requested {
            desired[request.identifier] = Spec(
                trigger: request.trigger,
                title: request.title,
                stopTitle: language == .zh ? "停止" : "Stop"
            )
        }

        func persist() {
            if let data = try? JSONEncoder().encode(registry) { defaults.set(data, forKey: registryKey) }
        }

        for (ruleID, entry) in registry {
            if liveIDs.contains(entry.alarmID) {
                if let spec = desired[ruleID], entry.installed == spec {
                    result.activeRuleIDs.insert(ruleID)
                    result.suppressNotificationsFor.insert(ruleID)
                    continue
                }
                do {
                    try manager.cancel(id: entry.alarmID)
                    liveIDs.remove(entry.alarmID)
                } catch {
                    guard let updated = try? manager.alarms,
                          !updated.contains(where: { $0.id == entry.alarmID }) else {
                        log.error("Could not clear an existing system alarm; withholding duplicate notification")
                        result.suppressNotificationsFor.insert(ruleID)
                        continue
                    }
                    liveIDs.remove(entry.alarmID)
                }
            }
            registry.removeValue(forKey: ruleID)
        }
        persist()

        for request in requested where !result.suppressNotificationsFor.contains(request.identifier) {
            guard let spec = desired[request.identifier] else { continue }
            let schedule: Alarm.Schedule
            switch spec.trigger {
            case .date(let fire):
                guard fire > Date() else { continue }
                schedule = .fixed(fire)
            case .daily(let hour, let minute):
                schedule = .relative(.init(
                    time: .init(hour: hour, minute: minute),
                    repeats: .weekly([.sunday, .monday, .tuesday, .wednesday, .thursday, .friday, .saturday])
                ))
            }

            // Verify the notification really left the queue; do not race two delivery backends.
            guard await beforeInstall(request) else { continue }
            if case .date(let due) = spec.trigger, due <= Date() { continue }
            let id = UUID()
            // Persist ownership before scheduling: a process interruption cannot leave an unowned alarm.
            registry[request.identifier] = Entry(alarmID: id)
            persist()
            do {
                let alert = AlarmPresentation.Alert(
                    title: LocalizedStringResource(stringLiteral: spec.title),
                    stopButton: AlarmButton(
                        text: LocalizedStringResource(stringLiteral: spec.stopTitle),
                        textColor: .white, systemImageName: "stop.circle"
                    ),
                    secondaryButton: nil, secondaryButtonBehavior: nil
                )
                let attributes = AlarmAttributes(
                    presentation: AlarmPresentation(alert: alert), metadata: Metadata(), tintColor: .accentColor
                )
                let configuration = AlarmManager.AlarmConfiguration<Metadata>.alarm(
                    schedule: schedule, attributes: attributes
                )
                _ = try await manager.schedule(id: id, configuration: configuration)
                registry[request.identifier]?.installed = spec
                result.activeRuleIDs.insert(request.identifier)
                result.suppressNotificationsFor.insert(request.identifier)
            } catch {
                log.error("Could not install a system alarm")
                if let updated = try? manager.alarms, !updated.contains(where: { $0.id == id }) {
                    registry.removeValue(forKey: request.identifier)
                } else {
                    result.suppressNotificationsFor.insert(request.identifier)
                }
            }
            persist()
        }
        return result
    }
    #endif
}
