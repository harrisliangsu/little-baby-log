import SwiftUI
import UIKit
import BabyLogKit

struct RecordReminderSheet: View {
    let language: ResolvedLanguage
    let babyID: UUID?
    let card: HomeCard?

    @Environment(\.dismiss) private var dismiss
    @Environment(\.openURL) private var openURL
    @State private var title: String
    @State private var delay = RecordReminderDelay()
    @State private var useSystemAlarm = false
    @State private var saving = false
    @State private var failure: OneShotRecordReminder.Failure?
    @State private var unknownFailure = false
    @State private var identifier = UUID()

    init(recordName: String, language: ResolvedLanguage, babyID: UUID? = nil, card: HomeCard? = nil) {
        self.language = language
        self.babyID = babyID
        self.card = card
        _title = State(initialValue: language == .zh ? "\(recordName)提醒" : "\(recordName) reminder")
    }

    var body: some View {
        NavigationStack {
            Form {
                Section(language == .zh ? "提醒内容" : "Reminder message") {
                    TextField(language == .zh ? "提醒内容" : "Reminder message", text: $title)
                        .accessibilityIdentifier("record-reminder-text")
                    if OneShotRecordReminder.supportsSystemAlarm {
                        Toggle(language == .zh ? "使用系统闹钟" : "Use system alarm", isOn: $useSystemAlarm)
                            .accessibilityIdentifier("record-reminder-alarm")
                        if useSystemAlarm {
                            Text(language == .zh
                                 ? "闹钟可在静音或专注模式下响铃。"
                                 : "An alarm can sound in Silent mode or Focus.")
                                .font(.footnote)
                                .foregroundStyle(.secondary)
                        }
                    } else {
                        Text(language == .zh
                             ? "通过通知提醒。系统闹钟需要 iOS 26 或更高版本。"
                             : "Uses a notification. System alarms require iOS 26 or later.")
                            .font(.footnote)
                            .foregroundStyle(.secondary)
                    }
                }
                Section(language == .zh ? "提醒时间" : "Remind after") {
                    Picker(language == .zh ? "天" : "Days", selection: $delay.days) {
                        ForEach(RecordReminderDelay.dayRange, id: \.self) { Text($0.formatted()).tag($0) }
                    }
                    .accessibilityIdentifier("record-reminder-days")
                    Picker(language == .zh ? "小时" : "Hours", selection: $delay.hours) {
                        ForEach(RecordReminderDelay.hourRange, id: \.self) { Text($0.formatted()).tag($0) }
                    }
                    .accessibilityIdentifier("record-reminder-hours")
                    Picker(language == .zh ? "分钟" : "Minutes", selection: $delay.minutes) {
                        ForEach(RecordReminderDelay.minuteRange, id: \.self) { Text($0.formatted()).tag($0) }
                    }
                    .accessibilityIdentifier("record-reminder-minutes")
                    TimelineView(.periodic(from: .now, by: 60)) { context in
                        if let fireDate = delay.fireDate(after: context.date) {
                            let time = fireDate.formatted(date: .abbreviated, time: .shortened)
                            Label(language == .zh ? "将于 \(time) 提醒" : "Reminds at \(time)", systemImage: "clock")
                                .accessibilityIdentifier("record-reminder-fire-time")
                        } else {
                            Text(language == .zh ? "请至少选择 1 分钟。" : "Choose at least 1 minute.")
                                .foregroundStyle(.secondary)
                        }
                    }
                }
                if let errorText {
                    Section {
                        Text(errorText).foregroundStyle(.red)
                        if failure == .notificationPermission || failure == .alarmPermission {
                            Button(language == .zh ? "打开系统设置" : "Open Settings") {
                                if let url = URL(string: UIApplication.openSettingsURLString) { openURL(url) }
                            }
                        }
                    }
                }
            }
            .disabled(saving)
            .navigationTitle(language == .zh ? "设置提醒" : "Set reminder")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .cancellationAction) {
                    Button(UICopy.t(.cancel, language)) { dismiss() }
                        .disabled(saving)
                        .accessibilityIdentifier("record-reminder-cancel")
                }
                ToolbarItem(placement: .confirmationAction) {
                    Button(UICopy.t(.save, language)) { save() }
                        .disabled(saving || cleanTitle.isEmpty || delay.interval == nil)
                        .accessibilityIdentifier("record-reminder-save")
                }
            }
        }
        .interactiveDismissDisabled(saving)
    }

    private var cleanTitle: String { title.trimmingCharacters(in: .whitespacesAndNewlines) }

    private func save() {
        guard !saving, !cleanTitle.isEmpty, delay.interval != nil else { return }
        saving = true
        failure = nil
        unknownFailure = false
        let text = cleanTitle
        let selectedDelay = delay
        let selectedAlarm = useSystemAlarm
        Task { @MainActor in
            defer { saving = false }
            do {
                try await OneShotRecordReminder.schedule(
                    id: identifier, title: text, delay: selectedDelay, systemAlarm: selectedAlarm,
                    babyID: babyID, card: card, language: language
                )
                dismiss()
            } catch let error as OneShotRecordReminder.Failure {
                failure = error
            } catch {
                unknownFailure = true
            }
        }
    }

    private var errorText: String? {
        switch failure {
        case .notificationPermission:
            return language == .zh ? "通知权限未开启，提醒没有保存。" : "Notifications are off. The reminder wasn't saved."
        case .alarmPermission:
            return language == .zh ? "闹钟权限未开启。可在设置中开启，或关闭系统闹钟选项后改用通知。" : "Alarm access is off. Enable it in Settings, or turn off system alarm and use a notification."
        case .alarmUnavailable:
            return language == .zh ? "这台设备不支持系统闹钟，可改用通知。" : "System alarms are unavailable on this device. You can use a notification instead."
        case .invalidDelay:
            return language == .zh ? "请选择有效的提醒时间。" : "Choose a valid reminder time."
        case nil:
            guard unknownFailure else { return nil }
            return language == .zh ? "提醒没有保存，请重试。" : "The reminder wasn't saved. Try again."
        }
    }
}
