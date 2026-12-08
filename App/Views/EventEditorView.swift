import SwiftUI
import UIKit
import CoreData
import BabyLogKit

enum EditorTarget: Identifiable {
    case new(EventKind)
    case breastBottle
    case edit(LogEvent)
    /// A widget tap. The draft is empty until Save. Home-card history uses a different screen.
    case card(HomeCard)
    /// An AI or import draft. Nothing is written until Save.
    case seeded(EventDraft)

    var id: String {
        switch self {
        case .new(let kind):
            return "new-" + kind.rawValue
        case .breastBottle:
            return "new-expressed-milk"
        case .edit(let event):
            return "edit-" + event.objectID.uriRepresentation().absoluteString
        case .card(let card):
            return "card-" + card.rawValue
        case .seeded(let draft):
            return "seed-" + draft.kind.rawValue + "-" + String(draft.startDate.timeIntervalSince1970)
        }
    }

    var homeCard: HomeCard? {
        if case .card(let card) = self { return card }
        return nil
    }
}

private enum VaccineLinkError: Error { case alreadyLinked }

/// Add or edit one log entry. Edits a value-type `EventDraft`, so Cancel discards everything.
struct EventEditorView: View {
    let baby: Baby
    let target: EditorTarget
    var onFinish: ((Bool) -> Void)? = nil

    @Environment(\.dismiss) private var dismiss
    @EnvironmentObject private var activity: BabyActivity
    @Environment(\.managedObjectContext) private var context
    @Environment(\.persistence) private var persistence
    @Environment(\.appTheme) private var theme
    @Environment(\.uiLanguage) private var language
    @AppStorage(Prefs.volumeUnit) private var volumeUnit: VolumeUnit = Prefs.defaultVolumeUnit
    @AppStorage(Prefs.unitSystem) private var unitSystem: UnitSystem = Prefs.defaultUnitSystem

    @State private var draft: EventDraft
    @State private var confirmDelete = false
    @State private var showRecordReminder = false
    @AppStorage("metricWeightGrams") private var weightInGrams = false
    @State private var recentNames: [String] = []
    @State private var accessory: EditorAccessory?

    private enum EditorAccessory: Identifiable {
        case notes, endTime, medicine, vaccine, food(SolidsFood?)
        var id: String {
            switch self {
            case .notes: return "notes"
            case .endTime: return "end-time"
            case .medicine: return "medicine"
            case .vaccine: return "vaccine"
            case .food(let item): return item?.id.uuidString ?? "new-food"
            }
        }
    }
    @State private var attemptedSave = false
    @State private var storageFailed = false
    @State private var vaccineLinkConflict = false
    @State private var isSaving = false
    @State private var didSave = false
    @State private var scheduledOneShotIDs: [UUID] = []
    @State private var initialStartDate: Date
    @State private var imperialPounds: Double
    @State private var imperialOunces: Double
    @State private var seededFormula = false
    @State private var formulaStartML = 60.0
    @State private var editedBottleAmount = false
    @State private var diaperCompanions = DiaperCompanions()
    /// Characters in the minute boxes. Save reads these even when the second binding is still 0.
    @State private var leftMinuteText = ""
    @State private var rightMinuteText = ""
    /// Stable for this form's state. A new id means SwiftUI rebuilt the form.
    @State private var formID = UUID()

    init(baby: Baby, target: EditorTarget, vaccineDoseID: String? = nil, onFinish: ((Bool) -> Void)? = nil) {
        self.baby = baby
        self.target = target
        self.onFinish = onFinish
        let initial: EventDraft
        switch target {
        case .new(let kind):
            initial = EventDraft(kind: kind)
        case .breastBottle:
            var bottle = EventDraft(kind: .bottle)
            bottle.bottleContent = .breastMilk
            initial = bottle
        case .edit(let event):
            var existing = EventDraft(event: event)
            if existing.kind == .vaccine, let vaccineDoseID { existing.vaccineDoseID = vaccineDoseID }
            initial = existing
        case .card(let card):
            initial = EventDraft(card: card)
        case .seeded(let draft):
            initial = draft
        }
        _draft = State(initialValue: initial)
        _initialStartDate = State(initialValue: initial.startDate)
        let imperial = UnitSystem.poundsOunces(fromKilograms: initial.weightKg)
        _imperialPounds = State(initialValue: Double(imperial.pounds))
        _imperialOunces = State(initialValue: imperial.ounces)
    }

    private var isEditing: Bool {
        if case .edit = target { return true }
        return false
    }

    private var canEditBaby: Bool {
        persistence.canEdit(baby)
    }

    private var screenTitle: String {
        let name = target.homeCard.map { Copy.card($0, language) }
            ?? (draft.kind == .bottle && draft.bottleContent == .breastMilk
                ? (language == .zh ? "母乳瓶喂" : "Expressed milk") : UICopy.kind(draft.kind, language))
        return isEditing ? "\(UICopy.t(.editPrefix, language))\(name)" : "\(UICopy.t(.newPrefix, language))\(language == .zh ? "" : " ")\(name)"
    }

    var body: some View {
        NavigationStack {
            VStack(spacing: 0) {
            Form {
                if !canEditBaby {
                    Section {
                        Text(language == .zh ? "此宝宝为只读共享，无法添加、修改或删除记录。" : "This shared baby is view-only and cannot be edited.")
                            .font(.footnote)
                            .foregroundStyle(.secondary)
                    }
                    .themedSection()
                }
                kindFields
                    .disabled(!canEditBaby)
                if !hasAdditionalFields {
                    Section { notesRow }
                    .themedSection()
                    .disabled(!canEditBaby)
                }
                if isEditing, canEditBaby {
                    Section {
                        Button(role: .destructive) {
                            confirmDelete = true
                        } label: {
                            Text(UICopy.t(.deleteEntry, language)).themedDestructive()
                        }
                    }
                    .themedSection()
                }
            }
            #if DEBUG
            .background(alignment: .topLeading) {
                VStack(alignment: .leading) {
                    Text(baby.displayName)
                        .frame(width: 1, height: 1)
                        .accessibilityIdentifier("composer-baby")
                    if let card = target.homeCard {
                        Text(card.rawValue)
                            .frame(width: 1, height: 1)
                            .accessibilityIdentifier("composer-card")
                    }
                }
                .opacity(0.01)
                .accessibilityElement(children: .contain)
            }
            #endif
            .onAppear {
                seedNewRecordIfNeeded()
                activity.beginForm(baby.uuid)
                SaveTrace.shared.record("appear form=\(SaveTrace.babyID(formID)) baby=\(SaveTrace.babyID(baby.uuid)) ctx=\(SaveTrace.contextID(context))")
            }
            .onDisappear {
                activity.endForm(baby.uuid)
                if !isEditing, !didSave, !scheduledOneShotIDs.isEmpty {
                    OneShotRecordReminder.cancel(ids: scheduledOneShotIDs)
                    scheduledOneShotIDs.removeAll()
                }
                SaveTrace.shared.record("disappear form=\(SaveTrace.babyID(formID)) close=\(SaveTrace.shared.lastClose)")
            }
            .onChange(of: unitSystem) { _, newSystem in
                if newSystem == .imperial {
                    let parts = UnitSystem.poundsOunces(fromKilograms: draft.weightKg)
                    imperialPounds = Double(parts.pounds)
                    imperialOunces = parts.ounces
                }
            }
            .themedList()
            .systemBarChrome()
            .scrollDismissesKeyboard(.interactively)
            .navigationTitle(screenTitle)
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .cancellationAction) {
                    Button(UICopy.t(.cancel, language)) {
                        closeSheet("cancel")
                    }
                }
                ToolbarItem(placement: .topBarTrailing) {
                    Button { showRecordReminder = true } label: {
                        Image(systemName: "bell")
                    }
                    .accessibilityLabel(language == .zh ? "添加提醒" : "Add reminder")
                    .accessibilityIdentifier("record-reminder-button")
                }
                ToolbarItemGroup(placement: .keyboard) {
                    Spacer()
                    Button(UICopy.t(.done, language)) {
                        SaveTrace.shared.record("keyboard-done form=\(SaveTrace.babyID(formID))")
                        if draft.kind == .breastfeed, !draft.isRunning {
                            ManualNursingSave.commit(fields: minuteFieldsAtSave(), into: &draft)
                        }
                        UIApplication.endEditing()
                    }
                }
            }
            .confirmationDialog(UICopy.t(.deleteConfirm, language), isPresented: $confirmDelete, titleVisibility: .visible) {
                Button(UICopy.t(.delete, language), role: .destructive) { deleteEntry() }
                Button(UICopy.t(.cancel, language), role: .cancel) {}
            }
            .sheet(item: $accessory) { route in
                accessorySheet(route)
                    .adoptedAppearance()
            }
            .sheet(isPresented: $showRecordReminder) {
                RecordReminderSheet(
                    recordName: target.homeCard.map { Copy.card($0, language) } ?? UICopy.kind(draft.kind, language),
                    language: language,
                    babyID: baby.uuid,
                    card: target.homeCard,
                    onScheduled: { scheduledOneShotIDs.append($0) }
                )
                .adoptedAppearance()
            }
            Button { save() } label: {
                Text(primaryActionTitle)
                    .font(.headline)
                    .frame(maxWidth: .infinity, minHeight: 48)
            }
            .buttonStyle(.borderedProminent)
            .disabled(!canEditBaby || isSaving)
            .accessibilityIdentifier("save-entry")
            .padding(.horizontal, 20)
            .padding(.vertical, 8)
            }
        }
        .interactiveDismissDisabled()
    }

    private var primaryActionTitle: String {
        if isNewActivityTimer { return language == .zh ? "开始计时" : "Start timer" }
        if case .edit = target { return language == .zh ? "保存修改" : "Save changes" }
        return language == .zh ? "记录" : "Log"
    }

    // MARK: Fields by kind

    private var kindFields: some View {
        kindSection
            .themedSection()
    }

    private var hasAdditionalFields: Bool {
        switch draft.kind {
        case .temperature, .water, .supplement, .vaccine, .memo, .bath, .outing, .custom: return true
        default: return false
        }
    }

    private var isNewActivityTimer: Bool {
        isManualNew && (draft.kind == .bath || draft.kind == .outing) && draft.isRunning
    }

    @ViewBuilder
    private var kindSection: some View {
        switch draft.kind {
        case .sleep:
            sleepFields
        case .breastfeed:
            nursingFields
        case .bottle:
            bottleFields
        case .solids:
            solidsFields
        case .diaper:
            diaperFields
        case .pump:
            pumpFields
        case .growth:
            growthFields
        case .medicine:
            medicineFields
        case .temperature, .water, .supplement, .vaccine, .memo, .bath, .outing, .custom:
            Section {
                AdditionalRecordFields(
                    draft: $draft, baby: baby,
                    editEnd: { openAccessory(.endTime) },
                    editNote: { openAccessory(.notes) },
                    editVaccine: { openAccessory(.vaccine) }
                )
                saveError
            }
        }
    }

    private var sleepFields: some View {
        Section {
            TimeValueRow(title: UICopy.t(.start, language), date: $draft.startDate)
            Toggle(UICopy.t(.stillAsleep, language), isOn: stillAsleep)
            RecordEndTimeRow(
                end: draft.endDate,
                supportingValue: draft.endDate == nil ? nil : DurationFormat.short(sleepSeconds),
                onTap: { openAccessory(.endTime) }
            )
            saveError
        }
    }

    private var nursingFields: some View {
        Section {
            TimeValueRow(title: UICopy.t(.start, language), date: $draft.startDate)
            if draft.isRunning {
                Text(UICopy.t(.timerRunning, language))
                    .font(.subheadline)
                    .foregroundStyle(theme.secondary)
            } else {
                NumberField(UICopy.t(.leftMinutes, language), value: minutesBinding(\.leftSeconds), unit: language == .zh ? "分钟" : "min", identifier: "breast-left-minutes", displayed: $leftMinuteText)
                    .frame(minHeight: 56)
                NumberField(UICopy.t(.rightMinutes, language), value: minutesBinding(\.rightSeconds), unit: language == .zh ? "分钟" : "min", identifier: "breast-right-minutes", displayed: $rightMinuteText)
                    .frame(minHeight: 56)
            }
            saveError
        }
    }

    private var bottleFields: some View {
        Section {
            TimeValueRow(title: UICopy.t(.time, language), date: $draft.startDate)
            optionalEndRow
            InlineAmountEditor(
                milliliters: $draft.amountML,
                unit: $volumeUnit,
                shortcuts: isManualNew && draft.bottleContent == .formula
                    ? RecordDefaults.formulaAmountShortcuts(startingAt: formulaStartML) : [],
                amountLabel: {
                    switch draft.bottleContent {
                    case .formula: return language == .zh ? "成品奶量" : "Prepared formula drunk"
                    case .breastMilk: return language == .zh ? "母乳量" : "Expressed milk amount"
                    case .other: return language == .zh ? "奶量" : "Amount"
                    }
                }()
            ) {
                editedBottleAmount = true
            }
            if target.homeCard != .formula, target.homeCard != .breastBottle, target.id != "new-expressed-milk" {
                Picker(UICopy.t(.contents, language), selection: $draft.bottleContent) {
                    ForEach(BottleContent.allCases) { content in
                        Text(UICopy.bottle(content, language)).tag(content)
                    }
                }
                .pickerStyle(.segmented)
                .onChange(of: draft.bottleContent) { previous, next in
                    guard isManualNew, !editedBottleAmount else { return }
                    if previous == .formula {
                        draft.amountML = 0
                    }
                    if next == .formula {
                        draft.amountML = formulaStartML
                    }
                }
            }
            saveError
        }
    }

    private var solidsFields: some View {
        Group {
            Section {
                TimeValueRow(title: UICopy.t(.time, language), date: $draft.startDate)
                optionalEndRow
            }
            .themedSection()
            Section {
                ForEach(currentFoods) { item in
                    accessoryRow(
                        item.name,
                        value: item.spoons.map { $0.formatted() + (language == .zh ? " 勺" : " spoons") },
                        identifier: "solids-item-\(item.id)"
                    ) { openAccessory(.food(item)) }
                }
                NumberField(
                    language == .zh ? "水" : "Water",
                    value: solidsWaterBinding,
                    unit: volumeUnit.symbol,
                    digits: volumeUnit == .ounces ? 1 : 0,
                    identifier: "solids-water"
                )
                saveError
            } header: {
                HStack {
                    Text(language == .zh ? "食物" : "Foods")
                    Spacer()
                    Button {
                        openAccessory(.food(nil))
                    } label: {
                        Image(systemName: "plus")
                            .font(.body.weight(.semibold))
                            .frame(width: 44, height: 44)
                            .contentShape(Rectangle())
                    }
                    .buttonStyle(.borderless)
                    .accessibilityLabel(language == .zh ? "添加食物" : "Add food")
                    .accessibilityIdentifier("solids-add")
                }
                .textCase(nil)
            }
            .themedSection()
        }
    }

    private var currentFoods: [SolidsFood] { draft.solids.items }

    private var optionalEndRow: some View {
        RecordEndTimeRow(end: draft.endDate, onTap: { openAccessory(.endTime) })
    }

    private var notesRow: some View {
        accessoryRow(
            draft.notes.isEmpty ? (language == .zh ? "添加备注" : "Add note") : (language == .zh ? "备注" : "Note"),
            value: draft.notes.isEmpty ? nil : draft.notes,
            icon: "text.bubble", identifier: "record-notes-button"
        ) { openAccessory(.notes) }
    }

    private func accessoryRow(_ title: String, value: String? = nil, icon: String? = nil,
                              identifier: String, onTap: @escaping () -> Void) -> some View {
        Button(action: onTap) {
            HStack(spacing: 8) {
                if let icon { Image(systemName: icon).imageScale(.small) }
                Text(title).foregroundStyle(theme.primaryText)
                Spacer(minLength: 8)
                if let value {
                    Text(value).foregroundStyle(.secondary).lineLimit(1)
                }
                Image(systemName: "chevron.right").font(.caption.weight(.semibold)).foregroundStyle(.secondary)
            }
            .frame(minHeight: 44)
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .accessibilityIdentifier(identifier)
    }

    private func openAccessory(_ route: EditorAccessory) {
        UIApplication.endEditing()
        accessory = route
    }

    @ViewBuilder
    private func accessorySheet(_ route: EditorAccessory) -> some View {
        switch route {
        case .notes:
            RecordNoteSheet(note: draft.notes) { draft.notes = $0 }
        case .endTime:
            let current = draft.endDate == draft.startDate && (draft.kind == .bath || draft.kind == .outing)
                ? nil : draft.endDate
            RecordEndTimeSheet(start: draft.startDate, end: current) { end in
                draft.endDate = end ?? ((draft.kind == .bath || draft.kind == .outing) ? draft.startDate : nil)
            }
        case .medicine:
            RecordNameSheet(kind: .medicine, name: draft.medicineName, recent: recentNames) { name, _ in
                draft.medicineName = name
            }
        case .vaccine:
            RecordVaccinePicker(baby: baby, initialName: draft.activityName, initialDoseID: draft.vaccineDoseID) { name, doseID in
                draft.activityName = name
                draft.vaccineDoseID = doseID
            }
        case .food(let item):
            let remove: (() -> Void)? = item.map { old in { removeFood(old.id) } }
            RecordNameSheet(kind: .food, name: item?.name ?? "", spoons: item?.spoons, recent: recentNames,
                            remove: remove) { name, spoons in
                if let item, let index = draft.solids.items.firstIndex(where: { $0.id == item.id }) {
                    draft.solids.items[index] = SolidsFood(id: item.id, name: name, spoons: spoons)
                } else {
                    draft.solids.items.append(SolidsFood(name: name, spoons: spoons))
                }
                draft.foodName = draft.solids.namesSummary
            }
        }
    }

    private func removeFood(_ id: UUID) {
        draft.solids.items.removeAll { $0.id == id }
        draft.foodName = draft.solids.namesSummary
    }

    private var diaperFields: some View {
        Section {
            TimeValueRow(title: UICopy.t(.time, language), date: $draft.startDate)
            if target.homeCard == nil {
                Picker(UICopy.kind(.diaper, language), selection: $draft.diaperKind) {
                    ForEach(DiaperKind.allCases) { kind in
                        Text(UICopy.diaper(kind, language)).tag(kind)
                    }
                }
                .pickerStyle(.segmented)
            }
            if draft.diaperKind == .dirty || draft.diaperKind == .mixed {
                StoolDetailsFields(detail: $draft.stoolDetail, language: language)
            }
            if isManualNew {
                DiaperCompanionFields(kind: draft.diaperKind, choices: $diaperCompanions, language: language)
            }
            saveError
        }
    }

    private var pumpFields: some View {
        Section {
            TimeValueRow(title: UICopy.t(.start, language), date: $draft.startDate)
            NumberField(UICopy.t(.pumpDuration, language), value: minutesBinding(\.pumpDuration), unit: language == .zh ? "分钟" : "min")
                .frame(minHeight: 56)
            NumberField(UICopy.t(.left, language), value: volumeBinding(\.leftML), unit: volumeUnit.symbol)
                .frame(minHeight: 56)
            NumberField(UICopy.t(.right, language), value: volumeBinding(\.rightML), unit: volumeUnit.symbol)
                .frame(minHeight: 56)
            saveError
        }
    }

    private var growthFields: some View {
        Section {
            TimeValueRow(title: UICopy.t(.time, language), date: $draft.startDate)
            if unitSystem == .metric {
                Picker(language == .zh ? "体重单位" : "Weight unit", selection: $weightInGrams) {
                    Text("kg").tag(false)
                    Text("g").tag(true)
                }
                .pickerStyle(.segmented)
                .accessibilityIdentifier("growth-weight-unit")
                NumberField(UICopy.t(.weight, language), value: displayedMetricWeight,
                            unit: weightInGrams ? "g" : "kg", digits: weightInGrams ? 0 : 3)
                    .id(weightInGrams)
            } else {
                NumberField(UICopy.t(.weight, language), value: poundsBinding, unit: "lb", digits: 0)
                NumberField(UICopy.t(.ounces, language), value: ouncesBinding, unit: "oz", digits: 1)
            }
            NumberField(UICopy.t(.length, language), value: lengthBinding(\.lengthCm), unit: unitSystem.lengthSymbol, identifier: "growth-length")
            NumberField(UICopy.t(.head, language), value: lengthBinding(\.headCm), unit: unitSystem.lengthSymbol)
                .frame(minHeight: 56)
            saveError
        }
    }

    private var medicineFields: some View {
        Section {
            TimeValueRow(title: UICopy.t(.time, language), date: $draft.startDate)
            accessoryRow(
                draft.medicineName.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty
                    ? (language == .zh ? "选择或添加药品" : "Choose or add medication")
                    : draft.medicineName,
                identifier: "medicine-select"
            ) { openAccessory(.medicine) }
            TextField(UICopy.t(.dose, language), text: $draft.dose,
                      prompt: Text(UICopy.t(.dose, language)).foregroundColor(.secondary))
                .frame(minHeight: 56)
            saveError
        }
    }

    @ViewBuilder
    private var saveError: some View {
        if vaccineLinkConflict {
            Text(language == .zh ? "该剂次已关联另一条记录。请先核对接种证。" : "That dose is already linked to another record. Check the vaccination record first.")
                .font(.footnote)
                .foregroundStyle(theme.destructive)
                .accessibilityIdentifier("vaccine-dose-link-conflict")
        } else if storageFailed {
            Text(language == .zh ? "记录没有写入。请重试，你填写的内容还在。" : "The record was not saved. Try again; your draft is still here.")
                .font(.footnote)
                .foregroundStyle(theme.destructive)
                .accessibilityIdentifier("record-storage-error")
        } else if attemptedSave, let message = draft.validationMessage {
            Text(UICopy.validation(message, language))
                .font(.footnote)
                .foregroundStyle(theme.destructive)
        }
    }

    private var isManualNew: Bool {
        switch target {
        case .new, .card, .breastBottle: return true
        case .edit, .seeded: return false
        }
    }

    private func seedNewRecordIfNeeded() {
        guard !seededFormula else { return }
        seededFormula = true
        if draft.kind == .medicine || draft.kind == .solids {
            let request = LogEvent.requestAll(baby: baby, kinds: [draft.kind])
            request.fetchLimit = 80
            var seen: Set<String> = []
            recentNames = Array(((try? context.fetch(request)) ?? []).flatMap { event -> [String] in
                if draft.kind == .medicine { return [event.medicineName ?? ""] }
                return SolidsDetail.reading(foodName: event.foodName, json: event.solidsDetail).items.map(\.name)
            }.compactMap { text -> String? in
                let name = text.trimmingCharacters(in: .whitespacesAndNewlines)
                guard !name.isEmpty, seen.insert(name.lowercased()).inserted else { return nil }
                return name
            }.prefix(12))
        }
        if !isManualNew {
            normalizeFoodDraft()
            return
        }
        let events = (try? context.fetch(LogEvent.requestAll(baby: baby))) ?? []
        switch target {
        case .edit, .seeded:
            return
        case .breastBottle:
            draft = RecordDefaults.newDraft(kind: .bottle, bottle: .breastMilk, events: events, now: .now, formulaBaby: baby)
        case .new(let kind):
            draft = RecordDefaults.newDraft(kind: kind, events: events, now: .now, formulaBaby: baby)
            if kind == .bottle { formulaStartML = draft.amountML }
        case .card(let card):
            switch card {
            case .breast:
                draft = RecordDefaults.newDraft(kind: .breastfeed, events: events, now: .now)
            case .formula:
                draft = RecordDefaults.newDraft(kind: .bottle, bottle: .formula, events: events, now: .now, formulaBaby: baby)
                formulaStartML = draft.amountML
            case .wet:
                draft = RecordDefaults.newDraft(kind: .diaper, diaper: .wet, events: events, now: .now)
            case .dirty:
                draft = RecordDefaults.newDraft(kind: .diaper, diaper: .dirty, events: events, now: .now)
            case .diaperChange:
                draft = RecordDefaults.newDraft(kind: .diaper, diaper: .dry, events: events, now: .now)
            case .breastBottle:
                draft = RecordDefaults.newDraft(kind: .bottle, bottle: .breastMilk, events: events, now: .now, formulaBaby: baby)
            default:
                draft = RecordDefaults.newDraft(kind: card.eventKind, events: events, now: .now, formulaBaby: baby)
            }
        }
        normalizeFoodDraft()
        initialStartDate = draft.startDate
        let imperial = UnitSystem.poundsOunces(fromKilograms: draft.weightKg)
        imperialPounds = Double(imperial.pounds)
        imperialOunces = imperial.ounces
        if draft.kind == .vaccine, draft.activityName.isEmpty, draft.vaccineDoseID == nil,
           let next = VaccineRecordChoices.next(for: baby, events: events, language: language) {
            draft.activityName = next.name
            draft.vaccineDoseID = next.doseID
        }
    }

    private func normalizeFoodDraft() {
        guard draft.kind == .solids, draft.solids.items.isEmpty else { return }
        let legacy = draft.foodName.trimmingCharacters(in: .whitespacesAndNewlines)
        if !legacy.isEmpty { draft.solids.items = [SolidsFood(name: legacy)] }
    }

    // MARK: Bindings

    private var displayedMetricWeight: Binding<Double> {
        Binding(
            get: { weightInGrams ? draft.weightKg * 1_000 : draft.weightKg },
            set: { draft.weightKg = weightInGrams ? $0 / 1_000 : $0 }
        )
    }

    private var sleepSeconds: TimeInterval {
        guard let end = draft.endDate else { return 0 }
        return max(0, end.timeIntervalSince(draft.startDate))
    }

    private var stillAsleep: Binding<Bool> {
        Binding(
            get: { draft.endDate == nil },
            set: { asleep in
                if asleep {
                    draft.endDate = nil
                } else {
                    draft.endDate = max(Date.now, draft.startDate.addingTimeInterval(60))
                }
            }
        )
    }

    private func minutesBinding(_ keyPath: WritableKeyPath<EventDraft, TimeInterval>) -> Binding<Double> {
        Binding(
            get: { draft[keyPath: keyPath] / 60 },
            set: { minutes in
                var copy = draft
                copy[keyPath: keyPath] = minutes * 60
                draft = copy
            }
        )
    }

    private func volumeBinding(_ keyPath: WritableKeyPath<EventDraft, Double>) -> Binding<Double> {
        Binding(
            get: { volumeUnit.value(fromMilliliters: draft[keyPath: keyPath]) },
            set: { draft[keyPath: keyPath] = volumeUnit.milliliters(from: $0) }
        )
    }

    private var solidsWaterBinding: Binding<Double> {
        Binding(
            get: { volumeUnit.value(fromMilliliters: draft.solids.waterML ?? 0) },
            set: { value in
                let ml = volumeUnit.milliliters(from: value)
                draft.solids.waterML = ml > 0 ? ml : nil
            }
        )
    }

    private func lengthBinding(_ keyPath: WritableKeyPath<EventDraft, Double>) -> Binding<Double> {
        Binding(
            get: { unitSystem.lengthValue(fromCentimeters: draft[keyPath: keyPath]) },
            set: { draft[keyPath: keyPath] = unitSystem.centimeters(fromLength: $0) }
        )
    }

    private var poundsBinding: Binding<Double> {
        Binding(
            get: { imperialPounds },
            set: { pounds in
                imperialPounds = pounds
                draft.weightKg = UnitSystem.kilograms(pounds: imperialPounds, ounces: imperialOunces)
            }
        )
    }

    private var ouncesBinding: Binding<Double> {
        Binding(
            get: { imperialOunces },
            set: { ounces in
                imperialOunces = ounces
                draft.weightKg = UnitSystem.kilograms(pounds: imperialPounds, ounces: imperialOunces)
            }
        )
    }

    // MARK: Actions

    private func adjustUntouchedStartDateIfNeeded(duration: TimeInterval, now: Date) {
        guard isManualNew, duration > 0,
              abs(draft.startDate.timeIntervalSince(initialStartDate)) < 1,
              draft.startDate.addingTimeInterval(duration) > now else { return }
        draft.startDate = now.addingTimeInterval(-duration)
        if draft.kind == .breastfeed, draft.endDate != nil {
            draft.endDate = now
        }
    }

    private func save() {
        guard canEditBaby, !isSaving else { return }
        isSaving = true
        defer { if !didSave { isSaving = false } }
        SaveTrace.shared.reset()
        storageFailed = false
        vaccineLinkConflict = false
        SaveTrace.shared.record("action form=\(SaveTrace.babyID(formID)) kind=\(draft.kind.rawValue)")
        if draft.kind == .bottle, draft.amountML == 0 {
            let live = LiveFieldText.text(identifier: "bottle-amount") ?? ""
            if let amount = NumberField.parse(live), amount.isFinite, amount > 0 {
                draft.amountML = volumeUnit.milliliters(from: amount)
            }
        }
        let now = Date.now
        if draft.kind == .breastfeed, !draft.isRunning {
            let fields = minuteFieldsAtSave()
            UIApplication.endEditing()
            if case .edit = target {
                ManualNursingSave.commit(fields: fields, into: &draft)
            } else {
                ManualNursingSave.commit(fields: fields, into: &draft)
                adjustUntouchedStartDateIfNeeded(duration: draft.leftSeconds + draft.rightSeconds, now: now)
                switch ManualNursingSave.save(draft: &draft, fields: fields, baby: baby, in: context, now: now) {
                case .saved: closeSheet("save")
                case .rejected: attemptedSave = true
                case .failed: storageFailed = true
                }
                return
            }
        } else {
            UIApplication.endEditing()
            if draft.kind == .pump {
                adjustUntouchedStartDateIfNeeded(duration: draft.pumpDuration, now: now)
            }
        }
        if draft.validationMessage != nil {
            attemptedSave = true
            return
        }
        let ownerID = baby.objectID
        let existingID: NSManagedObjectID?
        if case .edit(let event) = target { existingID = event.objectID } else { existingID = nil }
        let record = draft
        let allowsCompanions = isManualNew
        let companions = diaperCompanions
        do {
            try context.performIsolatedWrite { writer in
                let event: LogEvent
                if let existingID {
                    event = try writer.savedRecord(existingID, as: LogEvent.self)
                    guard event.baby?.objectID == ownerID else { throw IsolatedWriteError.recordUnavailable }
                } else {
                    let owner = try writer.savedRecord(ownerID, as: Baby.self)
                    event = LogEvent.create(kind: record.kind, for: owner, start: record.startDate, in: writer)
                }
                if record.kind == .vaccine, let doseID = record.vaccineDoseID, let owner = event.baby {
                    let peers = try writer.fetch(LogEvent.requestAll(baby: owner, kinds: [.vaccine]))
                    guard !peers.contains(where: { $0 !== event && $0.vaccineDoseID == doseID }) else {
                        throw VaccineLinkError.alreadyLinked
                    }
                }
                record.apply(to: event)
                if existingID != nil {
                    try WetDiaperLink.updateExistingChange(for: event, in: writer)
                } else if allowsCompanions {
                    try companions.create(for: event, in: writer)
                }
            }
            closeSheet("save")
        } catch VaccineLinkError.alreadyLinked {
            vaccineLinkConflict = true
        } catch {
            storageFailed = true
        }
    }

    private func closeSheet(_ reason: String) {
        if reason == "save" { didSave = true }
        SaveTrace.shared.markClosed(reason)
        SaveTrace.shared.record("close=\(reason) form=\(SaveTrace.babyID(formID))")
        if reason != "cancel" { Haptics.success() }
        onFinish?(reason == "save")
        dismiss()
    }

    /// Prefer the text actually drawn in the box. The SwiftUI binding can still be 0 while that text says 1.
    private func minuteFieldsAtSave() -> ManualNursingSave.Fields {
        ManualNursingSave.Fields(
            leftMinutesText: ManualNursingSave.choosing(
                live: LiveFieldText.text(identifier: "breast-left-minutes"),
                mirror: leftMinuteText
            ),
            rightMinutesText: ManualNursingSave.choosing(
                live: LiveFieldText.text(identifier: "breast-right-minutes"),
                mirror: rightMinuteText
            )
        )
    }

    private func deleteEntry() {
        guard canEditBaby, case .edit(let event) = target else { return }
        do {
            try WetDiaperLink.deleteRecords([event.objectID], in: context)
            closeSheet("delete")
        } catch {
            storageFailed = true
        }
    }
}

#Preview("New bottle") {
    EventEditorView(baby: PreviewData.baby, target: .new(.bottle))
        .previewEnvironment()
}

#Preview("New growth") {
    EventEditorView(baby: PreviewData.baby, target: .new(.growth))
        .previewEnvironment()
}

/// A wheel that stays on the form. `DatePicker` inside a `Form` collapses into a control that opens another panel.
private struct InlineTimeWheel: UIViewRepresentable {
    @Binding var date: Date
    let locale: Locale

    func makeUIView(context: Context) -> UIDatePicker {
        let picker = UIDatePicker()
        picker.preferredDatePickerStyle = .wheels
        picker.datePickerMode = .dateAndTime
        picker.locale = locale
        picker.accessibilityIdentifier = "time-wheel"
        picker.date = date
        picker.addTarget(context.coordinator, action: #selector(Coordinator.changed(_:)), for: .valueChanged)
        return picker
    }

    func updateUIView(_ picker: UIDatePicker, context: Context) {
        context.coordinator.date = $date
        if picker.locale != locale {
            picker.locale = locale
        }
        if abs(picker.date.timeIntervalSince(date)) > 0.5 {
            picker.date = date
        }
    }

    func makeCoordinator() -> Coordinator { Coordinator(date: $date) }

    final class Coordinator: NSObject {
        var date: Binding<Date>
        init(date: Binding<Date>) { self.date = date }
        @objc func changed(_ picker: UIDatePicker) { date.wrappedValue = picker.date }
    }
}

/// Time shortcuts and the wheel sit on the form. Nothing opens a second sheet.
struct TimeValueRow: View {
    let title: String
    @Binding var date: Date
    @Environment(\.uiLanguage) private var language
    @Environment(\.appTheme) private var theme
    @Environment(\.dynamicTypeSize) private var typeSize

    private var pickerLocale: Locale {
        Locale(identifier: language == .zh ? "zh-Hans" : "en")
    }

    var body: some View {
        VStack(alignment: .leading, spacing: 6) {
            Text(title)
                .font(.subheadline.weight(.semibold))
                .accessibilityIdentifier("time-heading")
            InlineTimeWheel(date: $date, locale: pickerLocale)
                .frame(maxWidth: .infinity)
                .frame(height: typeSize.isAccessibilitySize ? 196 : 154)
                .clipped()
                .background(theme.primaryText.opacity(0.06), in: RoundedRectangle(cornerRadius: 12))
                .accessibilityIdentifier("time-wheel")
            let layout = typeSize.isAccessibilitySize ? AnyLayout(VStackLayout(spacing: 4)) : AnyLayout(HStackLayout(spacing: 6))
            layout {
                shortcut(.now, UICopy.t(.now, language), "time-now")
                shortcut(.tenMinutes, language == .zh ? "10分钟前" : "10 min ago", "time-10")
                shortcut(.twentyMinutes, language == .zh ? "20分钟前" : "20 min ago", "time-20")
            }
        }
        .padding(.vertical, 4)
        .accessibilityElement(children: .contain)
    }

    private func shortcut(_ choice: LogTimeShortcut, _ title: String, _ identifier: String) -> some View {
        Button {
            date = choice.date(from: .now)
        } label: {
            Text(title)
                .font(.footnote.weight(.medium))
                .frame(maxWidth: .infinity, minHeight: 44)
                .contentShape(Rectangle())
        }
        .buttonStyle(.borderless)
        .accessibilityIdentifier(identifier)
    }
}

/// Logs the measured amount in the selected display unit; the draft always stores milliliters.
private struct InlineAmountEditor: View {
    @Binding var milliliters: Double
    @Binding var unit: VolumeUnit
    let shortcuts: [Double]
    let amountLabel: String?
    let onInput: () -> Void
    @Environment(\.uiLanguage) private var language
    @Environment(\.dynamicTypeSize) private var typeSize
    @ScaledMetric(relativeTo: .largeTitle) private var amountTextSize: CGFloat = 36
    @State private var text = ""
    @FocusState private var focused: Bool

    var body: some View {
        VStack(alignment: .leading, spacing: 8) {
            if let amountLabel {
                Text(amountLabel)
                    .font(.subheadline.weight(.semibold))
                    .accessibilityIdentifier("formula-amount-label")
            }
            let stackControls = typeSize >= .xxLarge
            let amountLayout = stackControls
                ? AnyLayout(VStackLayout(alignment: .trailing, spacing: 4))
                : AnyLayout(HStackLayout(spacing: 4))
            amountLayout {
                TextField("0", text: amountText)
                    .keyboardType(.decimalPad)
                    .font(.system(size: min(44, max(32, amountTextSize)), weight: .semibold, design: .rounded))
                    .monospacedDigit()
                    .multilineTextAlignment(.trailing)
                    .focused($focused)
                    .frame(minWidth: 64, minHeight: 52)
                    .layoutPriority(1)
                    .accessibilityIdentifier("bottle-amount")
                HStack(spacing: 4) {
                    Button {
                        apply(0)
                        focused = true
                    } label: {
                        Image(systemName: "xmark.circle.fill")
                            .font(.body)
                            .foregroundStyle(.secondary)
                            .frame(width: 44, height: 44)
                            .contentShape(Rectangle())
                    }
                    .buttonStyle(.borderless)
                    .disabled(text.isEmpty)
                    .opacity(text.isEmpty ? 0 : 1)
                    .accessibilityHidden(text.isEmpty)
                    .accessibilityIdentifier("bottle-amount-clear")
                    .accessibilityLabel(language == .zh ? "清空奶量" : "Clear amount")
                    Menu {
                        ForEach(VolumeUnit.allCases) { choice in
                            Button {
                                unit = choice
                            } label: {
                                if unit == choice {
                                    Label(choice.label(language), systemImage: "checkmark")
                                } else {
                                    Text(choice.label(language))
                                }
                            }
                            .accessibilityIdentifier("bottle-unit-\(choice.rawValue)")
                        }
                    } label: {
                        HStack(spacing: 4) {
                            Text(unit.symbol).font(.subheadline.weight(.medium))
                            Image(systemName: "chevron.down").font(.caption2)
                        }
                        .frame(minWidth: 44, minHeight: 44)
                    }
                    .buttonStyle(.borderless)
                    .accessibilityIdentifier("bottle-unit")
                    .accessibilityLabel(language == .zh ? "单位：\(unit.symbol)" : "Unit: \(unit.symbol)")

                    if amountLabel != nil {
                        stepButton(direction: -1, icon: "chevron.down", identifier: "bottle-amount-down")
                        stepButton(direction: 1, icon: "chevron.up", identifier: "bottle-amount-up")
                    }
                }
            }
            if !shortcuts.isEmpty {
                LazyVGrid(columns: Array(repeating: GridItem(.flexible(minimum: 44), spacing: 4),
                                             count: typeSize.isAccessibilitySize ? 2 : 4), spacing: 0) {
                    ForEach(shortcuts, id: \.self) { amount in
                        Button {
                            apply(amount)
                        } label: {
                            Text(formatted(amount))
                                .font(.footnote.weight(milliliters == amount ? .semibold : .regular))
                                .monospacedDigit()
                                .foregroundStyle(milliliters == amount ? Color.accentColor : Color.secondary)
                                .lineLimit(1)
                                .minimumScaleFactor(0.75)
                                .padding(.horizontal, 7)
                                .padding(.vertical, 3)
                                .background {
                                    if milliliters == amount {
                                        Capsule().fill(Color.accentColor.opacity(0.10))
                                    }
                                }
                                .frame(maxWidth: .infinity, minHeight: 44)
                                .contentShape(Rectangle())
                        }
                        .buttonStyle(.plain)
                        .accessibilityIdentifier("bottle-preset-\(Int(amount))")
                        .accessibilityLabel(unit.format(milliliters: amount))
                        .accessibilityAddTraits(milliliters == amount ? .isSelected : [])
                    }
                }
            }
        }
        .padding(.vertical, 4)
        .onAppear { refreshText() }
        .onChange(of: milliliters) { _, _ in
            if !focused { refreshText() }
        }
        .onChange(of: unit) { _, _ in refreshText() }
    }

    private func stepButton(direction: Double, icon: String, identifier: String) -> some View {
        let label: String
        switch (unit, direction < 0, language) {
        case (.milliliters, true, .zh): label = "减少 10 毫升"
        case (.milliliters, false, .zh): label = "增加 10 毫升"
        case (.milliliters, true, .en): label = "Decrease by 10 milliliters"
        case (.milliliters, false, .en): label = "Increase by 10 milliliters"
        case (.ounces, true, .zh): label = "减少 0.5 盎司"
        case (.ounces, false, .zh): label = "增加 0.5 盎司"
        case (.ounces, true, .en): label = "Decrease by 0.5 ounces"
        case (.ounces, false, .en): label = "Increase by 0.5 ounces"
        }
        return Button {
            switch unit {
            case .milliliters:
                apply(max(0, milliliters + direction * 10))
            case .ounces:
                let currentOz = unit.value(fromMilliliters: milliliters)
                let nextOz = max(0, ((currentOz + direction * 0.5) * 10).rounded() / 10)
                apply(unit.milliliters(from: nextOz))
            }
        } label: {
            Image(systemName: icon)
                .font(.body.weight(.semibold))
                .frame(width: 44, height: 44)
                .contentShape(Rectangle())
        }
        .buttonStyle(.borderless)
        .disabled(direction < 0 && milliliters <= 0)
        .accessibilityIdentifier(identifier)
        .accessibilityLabel(label)
    }

    private func formatted(_ amount: Double) -> String {
        NumberField.format(unit.value(fromMilliliters: amount), digits: 1)
    }

    private func refreshText() {
        text = milliliters > 0 ? formatted(milliliters) : ""
    }

    private func apply(_ amount: Double) {
        onInput()
        milliliters = amount
        text = amount > 0 ? formatted(amount) : ""
    }

    private var amountText: Binding<String> {
        Binding(
            get: { text },
            set: { newText in
                text = newText
                if newText.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty {
                    onInput()
                    milliliters = 0
                    return
                }
                guard let parsed = NumberField.parse(newText), parsed.isFinite, parsed >= 0 else {
                    onInput()
                    milliliters = 0
                    return
                }
                let converted = unit.milliliters(from: parsed)
                if converted.isFinite {
                    onInput()
                    milliliters = converted
                }
            }
        )
    }
}
