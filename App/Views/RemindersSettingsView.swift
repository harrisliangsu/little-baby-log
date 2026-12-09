import SwiftUI
import CoreData
import UIKit
import BabyLogKit

/// Settings > Reminders. Each baby has any number of rules, plus the existing nap-window estimate.
/// Rules live on this phone only. Edits go through `ReminderScheduler`, which replaces pending
/// notifications by identifier instead of stacking a second timer.
struct RemindersSettingsView: View {
    @FetchRequest(fetchRequest: Baby.lblAllByCreation()) private var babies: FetchedResults<Baby>
    @Environment(\.scenePhase) private var scenePhase
    @Environment(\.appTheme) private var theme
    @AppStorage(AppLanguage.storageKey) private var languageRaw = AppLanguage.storedDefault.rawValue

    @Environment(\.managedObjectContext) private var context
    @AppStorage(Prefs.selectedBabyID) private var selectedBabyID = ""
    @AppStorage(AIPreferences.enabledKey) private var aiEnabled = false
    @State private var settingsByBaby: [UUID: BabyReminderSettings] = [:]
    @State private var pickedBaby: UUID?
    @State private var panel: Panel?
    @State private var pending: Panel?

    private enum Panel: Identifiable {
        case templates, rule(UUID, CareRule, isNew: Bool), nap(UUID), ai(UUID)
        var id: String {
            switch self {
            case .templates: return "templates"
            case let .rule(baby, rule, _): return "rule-\(baby)-\(rule.id)"
            case let .nap(baby): return "nap-\(baby)"
            case let .ai(baby): return "ai-\(baby)"
            }
        }
    }

    @State private var permission: ReminderScheduler.Permission = .notDetermined
    @State private var oneShotReminders: [OneShotRecordReminder.Item] = []

    private var language: ResolvedLanguage {
        (AppLanguage(rawValue: languageRaw) ?? .zhHans).resolved()
    }

    var body: some View {
        Form {
            if permission == .denied {
                permissionSection
            }
            ForEach(babies, id: \.objectID) { baby in
                if let id = baby.uuid {
                    CareRulesBabySection(
                        babyID: id,
                        babyName: baby.displayName,
                        showName: babies.count > 1,
                        permission: $permission,
                        settings: binding(for: id),
                        edit: { panel = .rule(id, $0, isNew: false) },
                        editNap: { panel = .nap(id) }
                    )
                }
            }
            if !oneShotReminders.isEmpty {
                Section {
                    ForEach(oneShotReminders) { item in
                        HStack(spacing: 12) {
                            VStack(alignment: .leading, spacing: 2) {
                                Text(item.title)
                                Text(item.fireDate.formatted(date: .abbreviated, time: .shortened))
                                    .font(.footnote)
                                    .foregroundStyle(.secondary)
                            }
                            Spacer(minLength: 8)
                            Button(role: .destructive) {
                                OneShotRecordReminder.cancel(id: item.id)
                                oneShotReminders = OneShotRecordReminder.upcoming()
                            } label: {
                                Text(UICopy.t(.cancel, language))
                            }
                            .buttonStyle(.borderless)
                        }
                    }
                    .onDelete { offsets in
                        let ids = offsets.map { oneShotReminders[$0].id }
                        OneShotRecordReminder.cancel(ids: ids)
                        oneShotReminders = OneShotRecordReminder.upcoming()
                    }
                } header: {
                    Text(zh ? "临时单次提醒" : "One-time reminders")
                }
                .themedSection()
            }
            Section {
            } footer: {
                Text(Copy.deviceReminders(language))
            }
        }
        .themedList()
        .navigationTitle(Copy.reminders(language))
        .navigationBarTitleDisplayMode(.inline)
        .toolbar {
            ToolbarItem(placement: .topBarTrailing) {
                Button {
                    let ids = babies.compactMap(\.uuid)
                    pickedBaby = UUID(uuidString: selectedBabyID).flatMap { ids.contains($0) ? $0 : nil } ?? ids.first
                    panel = .templates
                } label: { Image(systemName: "plus") }
                .accessibilityLabel(zh ? "添加提醒" : "Add reminder")
                .accessibilityIdentifier("care-reminders-add")
                .disabled(babies.isEmpty)
            }
        }
        // One stable presenter for the entire screen. Do not attach a sheet to a lazy row.
        .sheet(item: $panel, onDismiss: {
            if let pending {
                self.pending = nil
                panel = pending
            }
        }) { destination in
            sheetContents(destination).adoptedAppearance()
        }
        .task {
            let store = ReminderSettingsStore()
            settingsByBaby = store.all().mapValues { $0.adoptingRules() }
            for (id, adopted) in settingsByBaby where store.settings(for: id) != adopted {
                store.save(adopted, for: id)
            }
            permission = await ReminderScheduler.shared.permission()
            oneShotReminders = OneShotRecordReminder.upcoming()
            ReminderScheduler.shared.registerCategories(language: language)
        }
        .onChange(of: scenePhase) { _, phase in
            if phase == .active {
                oneShotReminders = OneShotRecordReminder.upcoming()
                Task { permission = await ReminderScheduler.shared.permission() }
            }
        }
        .onChange(of: languageRaw) { _, _ in
            ReminderScheduler.shared.registerCategories(language: language)
        }
    }

    private var zh: Bool { language == .zh }

    private func next(_ destination: Panel) {
        pending = destination
        panel = nil
    }

    @ViewBuilder
    private func sheetContents(_ destination: Panel) -> some View {
        switch destination {
        case .templates:
            templates
        case let .rule(id, draft, isNew):
            CareRuleEditor(rule: draft, language: language, isNew: isNew) { edited in
                var settings = binding(for: id).wrappedValue
                if let index = settings.rules.firstIndex(where: { $0.id == edited.id }) {
                    settings.rules[index] = edited
                } else if isNew {
                    settings.rules.append(edited)
                }
                change(settings, for: id)
            } onDelete: { deleted in
                var settings = binding(for: id).wrappedValue
                settings.rules.removeAll { $0.id == deleted }
                change(settings, for: id)
            }
        case let .nap(id):
            NapReminderEditor(initial: binding(for: id).wrappedValue.napWindow, language: language) { updated in
                var settings = binding(for: id).wrappedValue
                settings.napWindow = updated
                change(settings, for: id)
            }
        case let .ai(id):
            if let baby = babies.first(where: { $0.uuid == id }) {
                AIChatView(baby: baby, reminder: true, onReminder: { next(.rule(id, $0, isNew: true)) })
            }
        }
    }

    private var templates: some View {
        NavigationStack {
            Form {
                if babies.count > 1 {
                    Picker(zh ? "宝宝" : "Baby", selection: $pickedBaby) {
                        ForEach(babies, id: \.objectID) { baby in
                            if let id = baby.uuid { Text(baby.displayName).tag(Optional(id)) }
                        }
                    }
                }
                if let id = pickedBaby, babies.contains(where: { $0.uuid == id }) {
                    Section {
                        Button(zh ? "每 3 小时喂奶" : "Feed every 3 hours") {
                            next(.rule(id, CareRuleTemplate.feedInterval(minutes: 180, anchor: .start, text: zh ? "喂奶" : "Feed"), isNew: true))
                        }
                        Button(zh ? "每天固定时间" : "Every day at a set time") {
                            next(.rule(id, CareRuleTemplate.daily(minutesOfDay: 9 * 60, text: zh ? "提醒" : "Reminder"), isNew: true))
                        }
                        Button(zh ? "喂奶后 30 分钟提醒我喝水" : "30 min after a feed, remind me to drink") {
                            next(.rule(id, CareRuleTemplate.caregiverAfterFeed(delayMinutes: 30, text: zh ? "照顾者喝水" : "Caregiver: drink water"), isNew: true))
                        }
                        // There is one nap window per baby, not a second rule to create.
                        if binding(for: id).wrappedValue.napWindow.isEnabled == false {
                            Button(zh ? "小睡提醒" : "Nap reminder") { next(.nap(id)) }
                                .accessibilityIdentifier("care-reminders-nap")
                        }
                    }
                    Section {
                        Button(zh ? "自定义提醒" : "Custom reminder") {
                            next(.rule(id, CareRuleTemplate.feedInterval(text: zh ? "喂奶" : "Feed"), isNew: true))
                        }
                        .accessibilityIdentifier("care-reminders-custom")
                        if aiEnabled, AIRuntime.access().maySend {
                            Button(zh ? "用一句话做提醒草稿" : "Draft a reminder from a sentence") { next(.ai(id)) }
                        }
                    }
                }
            }
            .themedList()
            .navigationTitle(zh ? "选择提醒" : "Choose a reminder")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .cancellationAction) {
                    Button(UICopy.t(.cancel, language)) { panel = nil }
                        .accessibilityIdentifier("care-reminders-templates-cancel")
                }
            }
        }
    }

    private func binding(for id: UUID) -> Binding<BabyReminderSettings> {
        Binding(get: { settingsByBaby[id] ?? BabyReminderSettings() }, set: { change($0, for: id) })
    }

    private func change(_ new: BabyReminderSettings, for babyID: UUID) {
        guard let baby = babies.first(where: { $0.uuid == babyID }) else { return }
        let old = settingsByBaby[babyID] ?? BabyReminderSettings()
        guard old != new else { return }
        settingsByBaby[babyID] = new
        let store = ReminderSettingsStore()
        store.save(new, for: babyID)
        WidgetSnapshotWriter.shared.refresh()
        let name = baby.displayName
        Task {
            let scheduler = ReminderScheduler.shared
            let previousAlarmIDs = Set(old.rules.filter { $0.isEnabled && $0.wantsSystemAlarm }.map(\.id))
            if new.rules.contains(where: { $0.isEnabled && $0.wantsSystemAlarm && !previousAlarmIDs.contains($0.id) }) {
                await CareRuleAlarmScheduler.requestPermissionIfNeeded()
            }
            await scheduler.refresh()
            let needsNotification = new.feedEvery.isEnabled || new.napWindow.isEnabled
                || new.daily.contains(where: \.isEnabled)
                || new.rules.contains { rule in
                    guard rule.isEnabled else { return false }
                    if !rule.wantsSystemAlarm || CareRuleAlarmScheduler.permission != .granted { return true }
                    var person = ReminderInputs.load(in: context, settings: store).first { $0.id == babyID }
                        ?? ReminderBaby(id: babyID, name: name, settings: new, lastFeed: nil)
                    person.settings = new
                    guard case .fires = CareRulePlanner.outlook(rule: rule, baby: person, now: .now, calendar: .current) else { return false }
                    let id = ReminderIdentifier.rule(babyID: babyID, ruleID: rule.id)
                    return !scheduler.activeAlarmRuleIDs.contains(id) && !scheduler.unresolvedAlarmRuleIDs.contains(id)
                }
            if needsNotification, permission == .notDetermined {
                permission = await scheduler.requestPermissionIfNeeded()
                await scheduler.refresh()
            }
        }
    }

    private var permissionSection: some View {
        Section {
            Label {
                Text(language == .zh ? "通知已关闭。" : "Notifications are off.")
            } icon: {
                Image(systemName: "bell.slash.fill")
                    .foregroundStyle(theme.isNight ? theme.destructive : .orange)
            }
            Button {
                if let url = URL(string: UIApplication.openSettingsURLString) {
                    UIApplication.shared.open(url)
                }
            } label: {
                Label(language == .zh ? "打开系统设置" : "Open Settings", systemImage: "gearshape.fill")
            }
        }
        .themedSection()
    }
}

private struct NapReminderEditor: View {
    @Environment(\.dismiss) private var dismiss
    @State private var draft: NapWindowReminder
    let language: ResolvedLanguage
    let save: (NapWindowReminder) -> Void

    init(initial: NapWindowReminder, language: ResolvedLanguage, save: @escaping (NapWindowReminder) -> Void) {
        var draft = initial
        draft.isEnabled = true
        _draft = State(initialValue: draft)
        self.language = language
        self.save = save
    }

    var body: some View {
        NavigationStack {
            Form {
                Picker(language == .zh ? "提前提醒" : "Remind before", selection: $draft.leadMinutes) {
                    ForEach(NapWindowReminder.allowedLeadMinutes, id: \.self) { minutes in
                        Text(language == .zh ? "\(minutes) 分钟" : "\(minutes) min").tag(minutes)
                    }
                }
                Toggle(language == .zh ? "也提醒夜间睡觉" : "Also remind for bedtime", isOn: $draft.includeBedtime)
            }
            .themedList()
            .navigationTitle(language == .zh ? "小睡提醒" : "Nap reminder")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .cancellationAction) {
                    Button(UICopy.t(.cancel, language)) { dismiss() }.accessibilityIdentifier("care-nap-cancel")
                }
                ToolbarItem(placement: .confirmationAction) {
                    Button(UICopy.t(.save, language)) { save(draft); dismiss() }.accessibilityIdentifier("care-nap-save")
                }
            }
        }
    }
}
