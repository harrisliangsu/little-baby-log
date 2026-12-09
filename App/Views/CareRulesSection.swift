import SwiftUI
import CoreData
import BabyLogKit

struct CareRulesBabySection: View {
    let babyID: UUID
    let babyName: String
    let showName: Bool
    @Binding var permission: ReminderScheduler.Permission
    @Binding var settings: BabyReminderSettings
    let edit: (CareRule) -> Void
    let editNap: () -> Void

    @Environment(\.managedObjectContext) private var context
    @Environment(\.appTheme) private var theme
    @AppStorage(AppLanguage.storageKey) private var languageRaw = AppLanguage.storedDefault.rawValue
    @ObservedObject private var scheduler = ReminderScheduler.shared
    @State private var cachedBaby: ReminderBaby?
    private let store = ReminderSettingsStore()

    init(babyID: UUID, babyName: String, showName: Bool, permission: Binding<ReminderScheduler.Permission>,
         settings: Binding<BabyReminderSettings>, edit: @escaping (CareRule) -> Void, editNap: @escaping () -> Void) {
        self.babyID = babyID
        self.babyName = babyName
        self.showName = showName
        _permission = permission
        _settings = settings
        self.edit = edit
        self.editNap = editNap
    }

    private var language: ResolvedLanguage {
        (AppLanguage(rawValue: languageRaw) ?? .zhHans).resolved()
    }

    var body: some View {
        Section {
            if settings.rules.isEmpty, !settings.napWindow.isEnabled {
                Text(language == .zh ? "还没有提醒" : "No reminders yet")
                    .foregroundStyle(theme.secondary)
            }
            ForEach(settings.rules) { rule in
                HStack {
                    Button {
                        edit(rule)
                    } label: {
                        VStack(alignment: .leading, spacing: 4) {
                            Text(ruleName(rule)).foregroundStyle(theme.primary)
                            if rule.isEnabled {
                                Text(preview(rule))
                                    .font(.footnote)
                                    .foregroundStyle(theme.secondary)
                            }
                        }
                        .frame(maxWidth: .infinity, minHeight: 44, alignment: .leading)
                        .contentShape(Rectangle())
                    }
                    .buttonStyle(.plain)
                    // Keep the edit target and on/off control as separate accessible actions.
                    Toggle(ruleName(rule), isOn: enabled(rule.id))
                        .labelsHidden()
                        .accessibilityLabel(ruleName(rule))
                }
            }
            .onDelete { offsets in
                settings.rules.remove(atOffsets: offsets)
            }
            if settings.napWindow.isEnabled {
                HStack {
                    Button(action: editNap) {
                        VStack(alignment: .leading, spacing: 4) {
                            Text(language == .zh ? "小睡提醒" : "Nap reminder").foregroundStyle(theme.primary)
                            Text(language == .zh
                                 ? "提前 \(settings.napWindow.leadMinutes) 分钟"
                                 : "\(settings.napWindow.leadMinutes) min before")
                                .font(.footnote).foregroundStyle(theme.secondary)
                        }
                        .frame(maxWidth: .infinity, minHeight: 44, alignment: .leading)
                        .contentShape(Rectangle())
                    }
                    .buttonStyle(.plain)
                    .accessibilityIdentifier("care-reminders-nap-edit")
                    Toggle(language == .zh ? "小睡提醒" : "Nap reminder", isOn: $settings.napWindow.isEnabled)
                        .labelsHidden()
                        .accessibilityIdentifier("care-reminders-nap-switch")
                }
            }
        } header: {
            Text(showName ? babyName : (language == .zh ? "已设提醒" : "Your reminders"))
        }
        .themedSection()
        .onAppear { reloadBaby() }
        .onChange(of: babyID) { _, _ in reloadBaby() }
        .onReceive(NotificationCenter.default.publisher(for: .NSManagedObjectContextDidSave, object: context)) { _ in
            reloadBaby()
        }
        .onReceive(NotificationCenter.default.publisher(for: NSManagedObjectContext.didMergeChangesObjectIDsNotification, object: context)) { _ in
            reloadBaby()
        }
    }

    private func reloadBaby() {
        cachedBaby = ReminderInputs.load(in: context, settings: store).first { $0.id == babyID }
    }

    private func ruleName(_ rule: CareRule) -> String {
        rule.reminderText.isEmpty ? (language == .zh ? "提醒" : "Reminder") : rule.reminderText
    }

    private func enabled(_ id: UUID) -> Binding<Bool> {
        Binding(
            get: { settings.rules.first { $0.id == id }?.isEnabled ?? false },
            set: { newValue in
                guard let index = settings.rules.firstIndex(where: { $0.id == id }) else { return }
                settings.rules[index].isEnabled = newValue
            }
        )
    }

    private func preview(_ rule: CareRule) -> String {
        switch outlook(rule, settings: settings) {
        case .disabled:
            return Copy.off(language)
        case .fires(let date, _):
            let next = (language == .zh ? "下次 " : "Next ") + date.formatted(date: .omitted, time: .shortened)
            guard rule.wantsSystemAlarm else { return next }
            let id = ReminderIdentifier.rule(babyID: babyID, ruleID: rule.id)
            if scheduler.activeAlarmRuleIDs.contains(id) {
                return next + (language == .zh ? " · 系统闹钟" : " · System alarm")
            }
            if scheduler.unresolvedAlarmRuleIDs.contains(id) {
                return next + (language == .zh ? " · 正在核对系统闹钟" : " · Checking system alarm")
            }
            if permission == .granted {
                return next + (language == .zh ? " · 改用通知" : " · Using notifications instead")
            }
            return next + (language == .zh ? " · 闹钟未启用，通知未授权" : " · Alarm unavailable; notifications not enabled")
        case .noBaseline:
            return Copy.noBaseline(language)
        case .waitingForEnd:
            return Copy.waitingForEnd(language)
        case .acknowledgedUntilNextRecord:
            return Copy.acknowledged(language)
        case .overdue:
            return Copy.overdue(language)
        }
    }

    private func outlook(_ rule: CareRule, settings: BabyReminderSettings) -> CareRuleOutlook {
        var person = cachedBaby ?? ReminderBaby(id: babyID, name: babyName, settings: settings, lastFeed: nil)
        person.settings = settings
        return CareRulePlanner.outlook(rule: rule, baby: person, now: .now, calendar: .current)
    }
}

struct CareRuleEditor: View {
    @Environment(\.dismiss) private var dismiss
    @State private var rule: CareRule
    let language: ResolvedLanguage
    let isNew: Bool
    let onSave: (CareRule) -> Void
    let onDelete: (UUID) -> Void
    @State private var showAdvanced = false
    @State private var advancedDraft: CareRule

    init(
        rule: CareRule, language: ResolvedLanguage, isNew: Bool = false,
        onSave: @escaping (CareRule) -> Void, onDelete: @escaping (UUID) -> Void
    ) {
        _rule = State(initialValue: rule)
        _advancedDraft = State(initialValue: rule)
        self.language = language
        self.isNew = isNew
        self.onSave = onSave
        self.onDelete = onDelete
    }

    var body: some View {
        NavigationStack {
            Form {
                Section {
                    TextField(language == .zh ? "提醒内容" : "Reminder", text: $rule.reminderText)
                    if case .fixedTime(let minutes) = rule.trigger {
                        DatePicker(
                            language == .zh ? "每天" : "Daily at",
                            selection: minutesBinding(minutes),
                            displayedComponents: .hourAndMinute
                        )
                    } else {
                        Stepper(minuteLabel, value: minutesBindingValue, in: 1...24 * 60)
                    }
                    if needsRecordOrFixedTime {
                        Text(language == .zh
                             ? "请在高级设置中选择记录类型，或改用每天固定时间。"
                             : "In Advanced settings, choose a record type or use a fixed daily time.")
                            .font(.footnote)
                            .foregroundStyle(.secondary)
                    }
                }
                .themedSection()
                Section {
                    Button {
                        advancedDraft = rule
                        showAdvanced = true
                    } label: {
                        Label(language == .zh ? "高级设置" : "Advanced settings", systemImage: "slider.horizontal.3")
                    }
                    .accessibilityIdentifier("care-rule-advanced")
                }
                .themedSection()
            }
            .themedList()
            .navigationTitle(editorTitle)
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .cancellationAction) {
                    Button(language == .zh ? "取消" : "Cancel") { dismiss() }
                        .accessibilityIdentifier("care-rule-cancel")
                }
                ToolbarItem(placement: .confirmationAction) {
                    Button(language == .zh ? "保存" : "Save") {
                        onSave(rule)
                        dismiss()
                    }
                    .disabled(needsRecordOrFixedTime)
                    .accessibilityIdentifier("care-rule-save")
                }
                if !isNew {
                    ToolbarItem(placement: .bottomBar) {
                        Button(language == .zh ? "删除" : "Delete", role: .destructive) {
                            onDelete(rule.id)
                            dismiss()
                        }
                    }
                }
            }
        }
        .sheet(isPresented: $showAdvanced) {
            NavigationStack {
                Form { Section { ruleOptions }.themedSection() }
                    .themedList()
                    .navigationTitle(language == .zh ? "高级设置" : "Advanced settings")
                    .navigationBarTitleDisplayMode(.inline)
                    .toolbar {
                        ToolbarItem(placement: .cancellationAction) {
                            Button(UICopy.t(.cancel, language)) { showAdvanced = false }
                                .accessibilityIdentifier("care-rule-advanced-cancel")
                        }
                        ToolbarItem(placement: .confirmationAction) {
                            Button(UICopy.t(.done, language)) {
                                rule = advancedDraft
                                showAdvanced = false
                            }
                            .accessibilityIdentifier("care-rule-advanced-done")
                        }
                    }
            }
            .adoptedAppearance()
        }
    }

    private var editorTitle: String {
        if isNew { return language == .zh ? "添加提醒" : "Add reminder" }
        return language == .zh ? "编辑提醒" : "Edit reminder"
    }

    @ViewBuilder
    private var ruleOptions: some View {
        Picker(language == .zh ? "怎么提醒" : "When", selection: triggerChoice) {
            Text(language == .zh ? "距最近一次" : "After the latest").tag(TriggerChoice.interval)
            Text(language == .zh ? "事件之后" : "Delay after it").tag(TriggerChoice.delay)
            Text(language == .zh ? "每天固定时间" : "Fixed time").tag(TriggerChoice.fixed)
        }
        .accessibilityIdentifier("care-rule-trigger")
        if showsRecordOptions {
            Picker(language == .zh ? "看哪类记录" : "Count from", selection: sourceChoice) {
                Text(language == .zh ? "任意喂养" : "Any feed").tag(SourceChoice.anyFeed)
                Text(Copy.card(.breast, language)).tag(SourceChoice.breast)
                Text(Copy.card(.formula, language)).tag(SourceChoice.formula)
                Text(Copy.card(.sleep, language)).tag(SourceChoice.sleep)
                Text(Copy.card(.wet, language)).tag(SourceChoice.wet)
                Text(Copy.card(.dirty, language)).tag(SourceChoice.dirty)
                Text(language == .zh ? "自定义，不对应记录" : "Custom, no record").tag(SourceChoice.custom)
            }
            Picker(language == .zh ? "从何时起算" : "Measure from", selection: anchorBinding) {
                Text(Copy.anchorStart(language)).tag(FeedIntervalAnchor.start)
                Text(Copy.anchorEnd(language)).tag(FeedIntervalAnchor.end)
            }
        }
        Toggle(language == .zh ? "静默时段" : "Quiet hours", isOn: quietOn)
        if OneShotRecordReminder.supportsSystemAlarm {
            Toggle(language == .zh ? "使用系统闹钟" : "Use system alarm", isOn: $advancedDraft.wantsSystemAlarm)
                .accessibilityIdentifier("care-rule-system-alarm")
            if advancedDraft.wantsSystemAlarm {
                Text(language == .zh
                     ? "闹钟可在静音或专注模式下响铃。若系统闹钟不可用，改用通知。"
                     : "An alarm can sound in Silent mode or Focus. If unavailable, reminders use notifications.")
                    .font(.footnote)
                    .foregroundStyle(.secondary)
            }
        }
    }

    private var showsRecordOptions: Bool {
        if case .fixedTime = advancedDraft.trigger { return false }
        return true
    }

    private var needsRecordOrFixedTime: Bool {
        guard case .custom = rule.source else { return false }
        switch rule.trigger {
        case .fixedTime: return false
        case .delayAfterEvent: return true
        case .intervalSinceLast: return rule.acknowledgedAt == nil
        }
    }

    private var minuteLabel: String {
        let minutes = rule.clampedMinutes ?? 0
        let remainder = minutes % 60
        let hours = minutes / 60
        let duration: String
        if language == .zh {
            if hours == 0 { duration = "\(minutes) 分钟" }
            else if remainder == 0 { duration = "\(hours) 小时" }
            else { duration = "\(hours) 小时 \(remainder) 分" }
        } else {
            if hours == 0 { duration = "\(minutes) min" }
            else if remainder == 0 { duration = "\(hours) h" }
            else { duration = "\(hours) h \(remainder) min" }
        }
        switch rule.trigger {
        case .delayAfterEvent: return language == .zh ? "延后 \(duration)" : "After \(duration)"
        default: return language == .zh ? "间隔 \(duration)" : "Interval: \(duration)"
        }
    }

    private var minutesBindingValue: Binding<Int> {
        Binding(
            get: { rule.clampedMinutes ?? 180 },
            set: { newValue in
                switch rule.trigger {
                case .intervalSinceLast(_, let anchor):
                    rule.trigger = .intervalSinceLast(minutes: newValue, anchor: anchor)
                case .delayAfterEvent(_, let anchor):
                    rule.trigger = .delayAfterEvent(minutes: newValue, anchor: anchor)
                case .fixedTime:
                    break
                }
            }
        )
    }

    private var anchorBinding: Binding<FeedIntervalAnchor> {
        Binding(
            get: {
                switch advancedDraft.trigger {
                case .intervalSinceLast(_, let anchor), .delayAfterEvent(_, let anchor): return anchor
                case .fixedTime: return .start
                }
            },
            set: { anchor in
                let minutes = advancedDraft.clampedMinutes ?? 180
                switch advancedDraft.trigger {
                case .intervalSinceLast:
                    advancedDraft.trigger = .intervalSinceLast(minutes: minutes, anchor: anchor)
                case .delayAfterEvent:
                    advancedDraft.trigger = .delayAfterEvent(minutes: minutes, anchor: anchor)
                case .fixedTime:
                    break
                }
            }
        )
    }

    private var quietOn: Binding<Bool> {
        Binding(
            get: { advancedDraft.quietHours != nil },
            set: { advancedDraft.quietHours = $0 ? (advancedDraft.quietHours ?? QuietHours()) : nil }
        )
    }

    private enum SourceChoice: Hashable {
        case anyFeed, breast, formula, sleep, wet, dirty, custom
    }

    private var sourceChoice: Binding<SourceChoice> {
        Binding(
            get: {
                switch advancedDraft.source {
                case .anyFeed: return .anyFeed
                case .card(.formula): return .formula
                case .card(.sleep): return .sleep
                case .card(.wet): return .wet
                case .card(.dirty): return .dirty
                case .card: return .breast
                case .custom: return .custom
                }
            },
            set: { choice in
                switch choice {
                case .anyFeed: advancedDraft.source = .anyFeed
                case .breast: advancedDraft.source = .card(.breast)
                case .formula: advancedDraft.source = .card(.formula)
                case .sleep: advancedDraft.source = .card(.sleep)
                case .wet: advancedDraft.source = .card(.wet)
                case .dirty: advancedDraft.source = .card(.dirty)
                case .custom: advancedDraft.source = .custom
                }
            }
        )
    }

    private enum TriggerChoice: Hashable { case interval, delay, fixed }

    private var triggerChoice: Binding<TriggerChoice> {
        Binding(
            get: {
                switch advancedDraft.trigger {
                case .intervalSinceLast: return .interval
                case .delayAfterEvent: return .delay
                case .fixedTime: return .fixed
                }
            },
            set: { choice in
                switch choice {
                case .interval:
                    advancedDraft.trigger = .intervalSinceLast(minutes: advancedDraft.clampedMinutes ?? 180, anchor: anchorBinding.wrappedValue)
                case .delay:
                    advancedDraft.trigger = .delayAfterEvent(minutes: advancedDraft.clampedMinutes ?? 30, anchor: anchorBinding.wrappedValue)
                case .fixed:
                    advancedDraft.trigger = .fixedTime(minutesOfDay: 9 * 60)
                }
            }
        )
    }

    private func minutesBinding(_ minutes: Int) -> Binding<Date> {
        Binding(
            get: {
                Calendar.current.date(from: DateComponents(year: 2020, month: 1, day: 1, hour: minutes / 60, minute: minutes % 60)) ?? .now
            },
            set: { date in
                let parts = Calendar.current.dateComponents([.hour, .minute], from: date)
                rule.trigger = .fixedTime(minutesOfDay: (parts.hour ?? 0) * 60 + (parts.minute ?? 0))
            }
        )
    }
}
