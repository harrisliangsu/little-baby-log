import SwiftUI
import CoreData
import BabyLogKit

struct CareRulesBabySection: View {
    let babyID: UUID
    let babyName: String
    let showName: Bool
    @Binding var permission: ReminderScheduler.Permission

    @Environment(\.managedObjectContext) private var context
    @Environment(\.appTheme) private var theme
    @AppStorage(AppLanguage.storageKey) private var languageRaw = AppLanguage.storedDefault.rawValue

    @State private var settings: BabyReminderSettings
    @State private var editor: EditorRoute?
    @State private var pendingAIDraft: CareRule?
    @ObservedObject private var scheduler = ReminderScheduler.shared
    @AppStorage(AIPreferences.enabledKey) private var aiEnabled = false
    @State private var showAIDraft = false
    @State private var showAdvanced = false
    @State private var showTemplates = false

    private struct EditorRoute: Identifiable {
        let rule: CareRule
        let isNew: Bool
        var id: UUID { rule.id }
    }

    private let store = ReminderSettingsStore()

    init(babyID: UUID, babyName: String, showName: Bool, permission: Binding<ReminderScheduler.Permission>) {
        self.babyID = babyID
        self.babyName = babyName
        self.showName = showName
        self._permission = permission
        var initial = ReminderSettingsStore().settings(for: babyID)
        let adopted = initial.adoptingRules()
        if adopted != initial {
            ReminderSettingsStore().save(adopted, for: babyID)
            initial = adopted
        }
        self._settings = State(initialValue: initial)
    }

    private var language: ResolvedLanguage {
        (AppLanguage(rawValue: languageRaw) ?? .zhHans).resolved()
    }

    var body: some View {
        Group {
            rulesSection
                .sheet(item: $editor) { route in
                    CareRuleEditor(rule: route.rule, language: language, isNew: route.isNew) { saved in
                        if route.isNew {
                            settings.rules.append(saved)
                        } else if let index = settings.rules.firstIndex(where: { $0.id == saved.id }) {
                            settings.rules[index] = saved
                        }
                    } onDelete: { id in
                        settings.rules.removeAll { $0.id == id }
                    }
                    .adoptedAppearance()
                }
                .sheet(isPresented: $showAIDraft, onDismiss: presentPendingAIDraft) {
                    if let baby = (try? context.fetch(Baby.lblAllByCreation()))?.first(where: { $0.uuid == babyID }) {
                        AIChatView(baby: baby, reminder: true, onReminder: { rule in
                            pendingAIDraft = rule
                            showAIDraft = false
                        })
                            .adoptedAppearance()
                    }
                }
            napSection
            advancedSection
        }
        .onChange(of: settings) { old, new in
            store.save(new, for: babyID)
            Task {
                let previousAlarmIDs = Set(old.rules.filter { $0.isEnabled && $0.wantsSystemAlarm }.map(\.id))
                let enabledAlarms = new.rules.filter { $0.isEnabled && $0.wantsSystemAlarm }
                if enabledAlarms.contains(where: { !previousAlarmIDs.contains($0.id) }) {
                    await CareRuleAlarmScheduler.requestPermissionIfNeeded()
                }
                await scheduler.refresh()
                // Request push/banner permission only for paths actually using local notifications,
                // not just because an AlarmKit-only rule was created.
                let needsNotification = new.feedEvery.isEnabled || new.napWindow.isEnabled
                    || new.daily.contains(where: \.isEnabled)
                    || new.rules.contains { rule in
                        guard rule.isEnabled else { return false }
                        if !rule.wantsSystemAlarm || CareRuleAlarmScheduler.permission != .granted { return true }
                        guard case .fires = outlook(rule, settings: new) else { return false }
                        let id = ReminderIdentifier.rule(babyID: babyID, ruleID: rule.id)
                        return !scheduler.activeAlarmRuleIDs.contains(id) && !scheduler.unresolvedAlarmRuleIDs.contains(id)
                    }
                if needsNotification, permission == .notDetermined {
                    permission = await scheduler.requestPermissionIfNeeded()
                    await scheduler.refresh()
                }
            }
        }
    }

    private func presentNewReminder(_ rule: CareRule) {
        editor = EditorRoute(rule: rule, isNew: true)
    }

    private func presentPendingAIDraft() {
        guard let pendingAIDraft else { return }
        self.pendingAIDraft = nil
        presentNewReminder(pendingAIDraft)
    }

    private var rulesSection: some View {
        Section {
            if settings.rules.isEmpty {
                Text(language == .zh ? "还没有提醒" : "No reminders yet")
                    .foregroundStyle(theme.secondary)
            }
            ForEach(settings.rules) { rule in
                HStack {
                    Button {
                        editor = EditorRoute(rule: rule, isNew: false)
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
            Button {
                showTemplates.toggle()
            } label: {
                HStack {
                    Label(language == .zh ? "添加提醒" : "Add reminder", systemImage: "plus.circle")
                    Spacer()
                    Image(systemName: showTemplates ? "chevron.down" : "chevron.right")
                        .font(.footnote.weight(.semibold))
                        .accessibilityHidden(true)
                }
                .frame(minHeight: 44)
                .contentShape(Rectangle())
            }
            .accessibilityValue(showTemplates
                                ? (language == .zh ? "已展开" : "Expanded")
                                : (language == .zh ? "已折叠" : "Collapsed"))
            .accessibilityIdentifier("care-reminders-add")
            if showTemplates {
                Button(language == .zh ? "每 3 小时喂奶" : "Feed every 3 hours") {
                    presentNewReminder(CareRuleTemplate.feedInterval(minutes: 180, anchor: .start, text: language == .zh ? "喂奶" : "Feed"))
                }
                Button(language == .zh ? "每天固定时间" : "Every day at a set time") {
                    presentNewReminder(CareRuleTemplate.daily(minutesOfDay: 9 * 60, text: language == .zh ? "提醒" : "Reminder"))
                }
                Button(language == .zh ? "喂奶后 30 分钟提醒我喝水" : "30 min after a feed, remind me to drink") {
                    presentNewReminder(CareRuleTemplate.caregiverAfterFeed(delayMinutes: 30, text: language == .zh ? "照顾者喝水" : "Caregiver: drink water"))
                }
            }
        } header: {
            Text(showName ? babyName : (language == .zh ? "已设提醒" : "Your reminders"))
        }
        .themedSection()
    }

    private var napSection: some View {
        Section {
            Toggle(language == .zh ? "小睡提醒" : "Nap reminder", isOn: $settings.napWindow.isEnabled)
        }
        .themedSection()
    }

    private var advancedSection: some View {
        Section {
            DisclosureGroup(isExpanded: $showAdvanced) {
                if settings.napWindow.isEnabled {
                    Picker(language == .zh ? "小睡提前提醒" : "Nap reminder lead time", selection: $settings.napWindow.leadMinutes) {
                        ForEach(NapWindowReminder.allowedLeadMinutes, id: \.self) { minutes in
                            Text(language == .zh ? "\(minutes) 分钟" : "\(minutes) min").tag(minutes)
                        }
                    }
                    Toggle(language == .zh ? "也提醒夜间睡觉" : "Also remind for bedtime", isOn: $settings.napWindow.includeBedtime)
                }
                Button {
                    presentNewReminder(CareRuleTemplate.feedInterval(text: language == .zh ? "喂奶" : "Feed"))
                } label: {
                    Label(language == .zh ? "自定义提醒" : "Custom reminder", systemImage: "slider.horizontal.3")
                }
                .accessibilityIdentifier("care-reminders-custom")
                if aiEnabled, AIRuntime.access().maySend {
                    Button {
                        showAIDraft = true
                    } label: {
                        Label(language == .zh ? "用一句话做提醒草稿" : "Draft a reminder from a sentence", systemImage: "sparkles")
                    }
                }
            } label: {
                Text(language == .zh ? "高级设置" : "Advanced settings")
                    .accessibilityIdentifier("care-reminders-advanced")
            }
        }
        .themedSection()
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
        let loaded = ReminderInputs.load(in: context, settings: store).first { $0.id == babyID }
        var person = loaded ?? ReminderBaby(id: babyID, name: babyName, settings: settings, lastFeed: nil)
        person.settings = settings
        return CareRulePlanner.outlook(rule: rule, baby: person, now: .now, calendar: .current)
    }
}

private struct CareRuleEditor: View {
    @Environment(\.dismiss) private var dismiss
    @State private var rule: CareRule
    let language: ResolvedLanguage
    let isNew: Bool
    let onSave: (CareRule) -> Void
    let onDelete: (UUID) -> Void
    @State private var showAdvanced = false

    init(
        rule: CareRule, language: ResolvedLanguage, isNew: Bool = false,
        onSave: @escaping (CareRule) -> Void, onDelete: @escaping (UUID) -> Void
    ) {
        _rule = State(initialValue: rule)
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
                Section {
                    DisclosureGroup(isExpanded: $showAdvanced) {
                        ruleOptions
                    } label: {
                        Text(language == .zh ? "高级设置" : "Advanced settings")
                            .accessibilityIdentifier("care-rule-advanced")
                    }
                }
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
            Toggle(language == .zh ? "使用系统闹钟" : "Use system alarm", isOn: $rule.wantsSystemAlarm)
                .accessibilityIdentifier("care-rule-system-alarm")
            if rule.wantsSystemAlarm {
                Text(language == .zh
                     ? "闹钟可在静音或专注模式下响铃。若系统闹钟不可用，改用通知。"
                     : "An alarm can sound in Silent mode or Focus. If unavailable, reminders use notifications.")
                    .font(.footnote)
                    .foregroundStyle(.secondary)
            }
        }
    }

    private var showsRecordOptions: Bool {
        if case .fixedTime = rule.trigger { return false }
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
                switch rule.trigger {
                case .intervalSinceLast(_, let anchor), .delayAfterEvent(_, let anchor): return anchor
                case .fixedTime: return .start
                }
            },
            set: { anchor in
                let minutes = rule.clampedMinutes ?? 180
                switch rule.trigger {
                case .intervalSinceLast:
                    rule.trigger = .intervalSinceLast(minutes: minutes, anchor: anchor)
                case .delayAfterEvent:
                    rule.trigger = .delayAfterEvent(minutes: minutes, anchor: anchor)
                case .fixedTime:
                    break
                }
            }
        )
    }

    private var quietOn: Binding<Bool> {
        Binding(
            get: { rule.quietHours != nil },
            set: { rule.quietHours = $0 ? (rule.quietHours ?? QuietHours()) : nil }
        )
    }

    private enum SourceChoice: Hashable {
        case anyFeed, breast, formula, sleep, wet, dirty, custom
    }

    private var sourceChoice: Binding<SourceChoice> {
        Binding(
            get: {
                switch rule.source {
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
                case .anyFeed: rule.source = .anyFeed
                case .breast: rule.source = .card(.breast)
                case .formula: rule.source = .card(.formula)
                case .sleep: rule.source = .card(.sleep)
                case .wet: rule.source = .card(.wet)
                case .dirty: rule.source = .card(.dirty)
                case .custom: rule.source = .custom
                }
            }
        )
    }

    private enum TriggerChoice: Hashable { case interval, delay, fixed }

    private var triggerChoice: Binding<TriggerChoice> {
        Binding(
            get: {
                switch rule.trigger {
                case .intervalSinceLast: return .interval
                case .delayAfterEvent: return .delay
                case .fixedTime: return .fixed
                }
            },
            set: { choice in
                switch choice {
                case .interval:
                    rule.trigger = .intervalSinceLast(minutes: rule.clampedMinutes ?? 180, anchor: anchorBinding.wrappedValue)
                case .delay:
                    rule.trigger = .delayAfterEvent(minutes: rule.clampedMinutes ?? 30, anchor: anchorBinding.wrappedValue)
                case .fixed:
                    rule.trigger = .fixedTime(minutesOfDay: 9 * 60)
                }
            }
        )
    }

    private func minutesBinding(_ minutes: Int) -> Binding<Date> {
        Binding(
            get: {
                Calendar.current.date(bySettingHour: minutes / 60, minute: minutes % 60, second: 0, of: .now) ?? .now
            },
            set: { date in
                let parts = Calendar.current.dateComponents([.hour, .minute], from: date)
                rule.trigger = .fixedTime(minutesOfDay: (parts.hour ?? 0) * 60 + (parts.minute ?? 0))
            }
        )
    }
}
