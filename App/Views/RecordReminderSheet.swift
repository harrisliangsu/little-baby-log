import SwiftUI
import UIKit
import BabyLogKit

struct RecordReminderSheet: View {
    let language: ResolvedLanguage
    let babyID: UUID?
    let card: HomeCard?
    let onScheduled: ((UUID) -> Void)?

    @Environment(\.dismiss) private var dismiss
    @Environment(\.openURL) private var openURL
    private let defaultTitle: String
    @State private var title: String
    @State private var customDelay = RecordReminderDelay(minutes: 30)
    @State private var timing = Timing.halfHour
    private enum Panel: String, Identifiable {
        case timing, custom, advanced
        var id: String { rawValue }
    }
    @State private var panel: Panel?
    @State private var nextPanel: Panel?
    @State private var editedDelay = RecordReminderDelay(minutes: 30)
    @State private var editedTitle = ""
    @State private var editedAlarm = false
    @State private var useSystemAlarm = false
    @State private var saving = false
    @State private var failure: OneShotRecordReminder.Failure?
    @State private var unknownFailure = false
    @State private var identifier = UUID()

    init(
        recordName: String,
        language: ResolvedLanguage,
        babyID: UUID? = nil,
        card: HomeCard? = nil,
        onScheduled: ((UUID) -> Void)? = nil
    ) {
        self.language = language
        self.babyID = babyID
        self.card = card
        self.onScheduled = onScheduled
        let suggestedTitle = language == .zh ? "\(recordName)提醒" : "\(recordName) reminder"
        self.defaultTitle = suggestedTitle
        _title = State(initialValue: suggestedTitle)
    }

    var body: some View {
        NavigationStack {
            Form {
                Section {
                    Button {
                        panel = .timing
                    } label: {
                        HStack {
                            Text(language == .zh ? "提醒我" : "Remind me")
                            Spacer()
                            Text(timing.label(language))
                                .foregroundStyle(.secondary)
                            Image(systemName: "chevron.right")
                                .font(.footnote.weight(.semibold))
                                .accessibilityHidden(true)
                        }
                        .frame(minHeight: 44)
                        .contentShape(Rectangle())
                    }
                    .accessibilityLabel(language == .zh ? "提醒我" : "Remind me")
                    .accessibilityIdentifier("record-reminder-timing")
                    .accessibilityValue(timing.label(language))
                    TimelineView(.periodic(from: .now, by: 60)) { context in
                        if let fireDate = delay.fireDate(after: context.date) {
                            let time = fireDate.formatted(date: .abbreviated, time: .shortened)
                            Label(language == .zh ? "将于 \(time) 提醒" : "Reminds at \(time)", systemImage: "clock")
                                .font(.footnote)
                                .foregroundStyle(.secondary)
                                .accessibilityIdentifier("record-reminder-fire-time")
                        } else {
                            Text(language == .zh ? "请至少选择 1 分钟。" : "Choose at least 1 minute.")
                                .font(.footnote)
                                .foregroundStyle(.secondary)
                        }
                    }
                }
                .themedSection()
                Section {
                    Button {
                        editedTitle = title
                        editedAlarm = useSystemAlarm
                        panel = .advanced
                    } label: {
                        HStack {
                            Text(language == .zh ? "高级设置" : "Advanced settings")
                            Spacer()
                            Image(systemName: "chevron.right").font(.footnote.weight(.semibold))
                                .foregroundStyle(.secondary)
                        }
                        .frame(minHeight: 44)
                    }
                    .accessibilityIdentifier("record-reminder-advanced")
                }
                .themedSection()
                if let errorText {
                    Section {
                        Text(errorText).foregroundStyle(.red)
                        if failure == .notificationPermission || failure == .alarmPermission {
                            Button(language == .zh ? "打开系统设置" : "Open Settings") {
                                if let url = URL(string: UIApplication.openSettingsURLString) { openURL(url) }
                            }
                        }
                    }
                    .themedSection()
                }
            }
            .themedList()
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
                        .disabled(saving || delay.interval == nil)
                        .accessibilityIdentifier("record-reminder-save")
                }
            }
        }
        .sheet(item: $panel, onDismiss: {
            if let nextPanel {
                self.nextPanel = nil
                panel = nextPanel
            }
        }) { item in
            NavigationStack {
                Group {
                    switch item {
                    case .timing: timingPage
                    case .custom: customPage
                    case .advanced: advancedPage
                    }
                }
                .toolbar {
                    ToolbarItem(placement: .cancellationAction) {
                        Button(UICopy.t(.cancel, language)) { panel = nil }
                            .accessibilityIdentifier("record-reminder-panel-cancel")
                    }
                }
            }
            .adoptedAppearance()
        }
        .interactiveDismissDisabled(saving)
    }

    private var timingPage: some View {
        Form {
            Section { timingOptions }
                .themedSection()
        }
        .themedList()
        .navigationTitle(language == .zh ? "提醒时间" : "Reminder time")
        .navigationBarTitleDisplayMode(.inline)
    }

    private var customPage: some View {
        Form { Section { customTiming }.themedSection() }
            .themedList()
            .navigationTitle(language == .zh ? "自定义时长" : "Custom delay")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .confirmationAction) {
                    Button(UICopy.t(.done, language)) {
                        customDelay = editedDelay
                        timing = .custom
                        panel = nil
                    }
                    .disabled(editedDelay.interval == nil)
                    .accessibilityIdentifier("record-reminder-timing-done")
                }
            }
    }

    private var advancedPage: some View {
        Form {
            Section {
                TextField(language == .zh ? "提醒内容" : "Reminder message", text: $editedTitle)
                    .accessibilityIdentifier("record-reminder-text")
                if OneShotRecordReminder.supportsSystemAlarm {
                    Toggle(language == .zh ? "使用系统闹钟" : "Use system alarm", isOn: $editedAlarm)
                        .accessibilityIdentifier("record-reminder-alarm")
                }
            } footer: {
                if !OneShotRecordReminder.supportsSystemAlarm {
                    Text(language == .zh ? "系统闹钟需要 iOS 26 或更高版本。" : "System alarms require iOS 26 or later.")
                }
            }
            .themedSection()
        }
        .themedList()
        .navigationTitle(language == .zh ? "高级设置" : "Advanced settings")
        .navigationBarTitleDisplayMode(.inline)
        .toolbar {
            ToolbarItem(placement: .confirmationAction) {
                Button(UICopy.t(.done, language)) {
                    title = editedTitle
                    useSystemAlarm = editedAlarm
                    panel = nil
                }
                    .accessibilityIdentifier("record-reminder-advanced-done")
            }
        }
    }

    private var timingOptions: some View {
        ForEach(Timing.allCases, id: \.self) { choice in
            Button {
                if choice == .custom {
                    editedDelay = customDelay
                    nextPanel = .custom
                } else {
                    timing = choice
                }
                panel = nil
            } label: {
                HStack {
                    Text(choice.label(language))
                    Spacer()
                    if timing == choice {
                        Image(systemName: "checkmark").accessibilityHidden(true)
                    }
                }
                .frame(maxWidth: .infinity, minHeight: 44, alignment: .leading)
                .contentShape(Rectangle())
            }
            .buttonStyle(.plain)
            .accessibilityAddTraits(timing == choice ? [.isSelected] : [])
            .accessibilityIdentifier("record-reminder-option-\(choice.rawValue)")
        }
    }

    private enum Timing: String, CaseIterable {
        case quarterHour, halfHour, hour, twoHours, custom

        func label(_ language: ResolvedLanguage) -> String {
            switch self {
            case .quarterHour: return language == .zh ? "15 分钟后" : "In 15 minutes"
            case .halfHour: return language == .zh ? "30 分钟后" : "In 30 minutes"
            case .hour: return language == .zh ? "1 小时后" : "In 1 hour"
            case .twoHours: return language == .zh ? "2 小时后" : "In 2 hours"
            case .custom: return language == .zh ? "自定义" : "Custom"
            }
        }

        var delay: RecordReminderDelay? {
            switch self {
            case .quarterHour: return RecordReminderDelay(minutes: 15)
            case .halfHour: return RecordReminderDelay(minutes: 30)
            case .hour: return RecordReminderDelay(hours: 1, minutes: 0)
            case .twoHours: return RecordReminderDelay(hours: 2, minutes: 0)
            case .custom: return nil
            }
        }
    }

    @ViewBuilder
    private var customTiming: some View {
        Picker(language == .zh ? "天" : "Days", selection: $editedDelay.days) {
            ForEach(RecordReminderDelay.dayRange, id: \.self) { Text($0.formatted()).tag($0) }
        }
        .accessibilityIdentifier("record-reminder-days")
        Picker(language == .zh ? "小时" : "Hours", selection: $editedDelay.hours) {
            ForEach(RecordReminderDelay.hourRange, id: \.self) { Text($0.formatted()).tag($0) }
        }
        .accessibilityIdentifier("record-reminder-hours")
        Picker(language == .zh ? "分钟" : "Minutes", selection: $editedDelay.minutes) {
            ForEach(RecordReminderDelay.minuteRange, id: \.self) { Text($0.formatted()).tag($0) }
        }
        .accessibilityIdentifier("record-reminder-minutes")
    }

    private var delay: RecordReminderDelay { timing.delay ?? customDelay }

    private var cleanTitle: String { title.trimmingCharacters(in: .whitespacesAndNewlines) }

    private func save() {
        guard !saving, delay.interval != nil else { return }
        saving = true
        failure = nil
        unknownFailure = false
        let text = cleanTitle.isEmpty ? defaultTitle : cleanTitle
        let selectedDelay = delay
        let selectedAlarm = useSystemAlarm
        Task { @MainActor in
            defer { saving = false }
            do {
                try await OneShotRecordReminder.schedule(
                    id: identifier, title: text, delay: selectedDelay, systemAlarm: selectedAlarm,
                    babyID: babyID, card: card, language: language
                )
                onScheduled?(identifier)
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
