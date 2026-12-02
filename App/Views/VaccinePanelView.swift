import BabyLogKit
import CoreData
import CoreLocation
import SwiftUI

struct VaccinePanelView: View {
    @ObservedObject var baby: Baby
    @FetchRequest private var events: FetchedResults<LogEvent>
    @Environment(\.uiLanguage) private var language
    @Environment(\.appTheme) private var theme
    @ScaledMetric(relativeTo: .footnote) private var columnScale: CGFloat = 1
    @AppStorage("vaccine.panel.city") private var selectedCity = ""
    @AppStorage("vaccine.panel.outsideChina") private var outsideChina = false
    @AppStorage("vaccine.panel.hasCityPreference") private var hasCityPreference = false
    @AppStorage("vaccine.panel.didTryAuthorizedLookup") private var didTryAuthorizedLookup = false
    @StateObject private var locator = VaccineCityLocator()
    @State private var tab: Tab = .upcoming
    @State private var ascendingDate = true
    @State private var editingCity = false
    @State private var cityDraft = ""
    @State private var detail: VaccineDetail?
    @State private var editorAction: EditorAction?

    var onAdd: (VaccinePlannedDose?) -> Void
    var onEdit: (LogEvent) -> Void
    var onLink: ((LogEvent, VaccinePlannedDose) -> Void)?

    init(baby: Baby, onAdd: @escaping (VaccinePlannedDose?) -> Void, onEdit: @escaping (LogEvent) -> Void,
         onLink: ((LogEvent, VaccinePlannedDose) -> Void)? = nil) {
        _baby = ObservedObject(wrappedValue: baby)
        _events = FetchRequest(fetchRequest: LogEvent.requestAll(baby: baby, kinds: [.vaccine]))
        self.onAdd = onAdd
        self.onEdit = onEdit
        self.onLink = onLink
    }

    private enum Tab: String, CaseIterable, Identifiable {
        case upcoming, recorded, guide
        var id: String { rawValue }
    }

    private enum EditorAction {
        case add(VaccinePlannedDose), edit(LogEvent), link(LogEvent, VaccinePlannedDose)
    }

    private enum VaccineDetail: Identifiable {
        case dose(VaccinePlannedDose), record(LogEvent), guide(VaccineEntry)

        var id: String {
            switch self {
            case .dose(let dose): return "dose-\(dose.id)"
            case .record(let record): return "record-\(record.objectID.uriRepresentation())"
            case .guide(let entry): return "guide-\(entry.id)"
            }
        }
    }

    private func t(_ chinese: String, _ english: String) -> String {
        language == .zh ? chinese : english
    }

    private var coverage: VaccineCity {
        guard !outsideChina else { return .national }
        let normalized = selectedCity.trimmingCharacters(in: .whitespacesAndNewlines).lowercased()
        switch normalized {
        case "杭州", "杭州市", "hangzhou": return .hangzhou
        case "东莞", "东莞市", "dongguan": return .dongguan
        default: return .national
        }
    }

    private var locale: Locale { Locale(identifier: language == .zh ? "zh_CN" : "en") }

    private func cityName(_ city: VaccineCity) -> String {
        city == .national ? t("中国大陆全国参考", "Mainland China reference") : city.displayName(in: locale)
    }

    private var unlinkedRecords: [LogEvent] {
        events.filter { $0.vaccineDoseID == nil }
    }

    private var cityDisplay: String {
        if selectedCity.isEmpty {
            return hasCityPreference ? cityName(.national) : t("未设置", "Not set")
        }
        return coverage == .national ? selectedCity : cityName(coverage)
    }

    private var catalog: VaccineCatalog { VaccineCatalog(city: coverage) }
    private var title: String { t("疫苗面板", "Vaccines") }

    private var upcoming: [VaccinePlannedDose] {
        guard !outsideChina, let birth = baby.birthDate, birth <= .now else { return [] }
        return catalog.plannedDoses(birthDate: birth, excluding: Set(events.compactMap(\.vaccineDoseID)))
    }

    private var coverageNote: String {
        if outsideChina {
            return t("未覆盖当前城市，不生成当地接种计划。", "This city is not covered. No local schedule is shown.")
        }
        if selectedCity.isEmpty {
            return hasCityPreference ? t("显示中国大陆全国参考。", "Showing the mainland China reference.") :
                t("尚未设置城市，显示全国参考。", "No city selected. Showing the national reference.")
        }
        if coverage == .national {
            return t("暂无该城市的已核验资料，显示全国参考。", "No verified local data. Showing the national reference.")
        }
        return t("全国参考与已收录的当地官方资料。", "National reference and available official local guidance.")
    }

    var body: some View {
        List {
            Section {
                Button(action: showCityEditor) {
                    HStack(alignment: .center, spacing: 12) {
                        Image(systemName: "location")
                            .font(.body.weight(.medium))
                            .foregroundStyle(theme.accent)
                            .accessibilityHidden(true)
                        VStack(alignment: .leading, spacing: 4) {
                            Text(t("接种城市", "Vaccination city"))
                                .font(.caption)
                                .foregroundStyle(theme.secondary)
                            Text(cityDisplay)
                                .font(.headline)
                        }
                        Spacer(minLength: 8)
                        Image(systemName: "chevron.right")
                            .font(.footnote.weight(.semibold))
                            .foregroundStyle(theme.secondary)
                            .accessibilityHidden(true)
                    }
                    .frame(minHeight: 44)
                    .contentShape(Rectangle())
                }
                .buttonStyle(.plain)
                .accessibilityIdentifier("vaccine-city")
                if !hasCityPreference { currentCityControls }
            } footer: {
                Text(coverageNote)
            }
            .themedSection()

            Section {
                Picker(title, selection: $tab) {
                    Text(t("接种参考", "Schedule")).tag(Tab.upcoming)
                    Text(t("已接种", "Recorded")).tag(Tab.recorded)
                    Text(t("疫苗说明", "Guide")).tag(Tab.guide)
                }
                .pickerStyle(.segmented)
                .controlChrome()
                .accessibilityIdentifier("vaccine-segment")
            }
            .themedSection()

            switch tab {
            case .upcoming: upcomingSection
            case .recorded: recordedSection
            case .guide: guideSection
            }

            Section {
                ForEach(catalog.sources, id: \.id) { source in
                    sourceLink(source)
                }
            } header: {
                Text(t("官方资料", "Official sources"))
            } footer: {
                Text(t("资料核验：\(VaccineCatalog.verifiedOn)", "Sources checked: \(VaccineCatalog.verifiedOn)"))
            }
            .themedSection()
        }
        .themedList()
        .themedForeground()
        .navigationTitle(title)
        .navigationBarTitleDisplayMode(.inline)
        .systemBarChrome()
        .toolbar {
            ToolbarItem(placement: .topBarTrailing) {
                Button { onAdd(nil) } label: { Image(systemName: "plus") }
                    .accessibilityLabel(t("添加已接种记录", "Add vaccination record"))
                    .accessibilityIdentifier("vaccine-add")
            }
        }
        .sheet(isPresented: $editingCity, onDismiss: { locator.cancel() }) {
            citySheet
                .adoptedAppearance()
        }
        .sheet(item: $detail, onDismiss: openEditorAfterDetail) { item in
            detailSheet(item)
                .adoptedAppearance()
        }
        .onChange(of: locator.result) { _, result in
            guard let result, editingCity || !hasCityPreference else { return }
            selectedCity = result.city
            outsideChina = result.outsideChina
            hasCityPreference = true
            editingCity = false
        }
        .onAppear {
            guard !hasCityPreference, selectedCity.isEmpty, !didTryAuthorizedLookup else { return }
            if locator.locate(authorizedOnly: true) {
                didTryAuthorizedLookup = true
            }
        }
        .onDisappear {
            if !editingCity { locator.cancel() }
        }
    }

    private struct TableRow: Identifiable {
        let id: String
        let identifier: String
        let date: Date?
        let vaccine: String
        let dose: String
        let funding: String
        let status: String
        let detail: VaccineDetail
    }

    private enum TableColumn: String, CaseIterable, Identifiable {
        case date, vaccine, dose, funding, status
        var id: Self { self }
    }

    private var upcomingSection: some View {
        Section {
            let rows = upcoming.map { dose in
                TableRow(
                    id: dose.id,
                    identifier: dose.isStartingAgeOnly ? "vaccine-milestone-\(dose.entry.id)" : "vaccine-dose-\(dose.id)",
                    date: dose.referenceDate,
                    vaccine: dose.entry.name(in: locale),
                    dose: doseCell(dose),
                    funding: shortFunding(dose.entry.funding),
                    status: dose.isStartingAgeOnly ? t("起始参考", "Starting age") : t("待确认", "To confirm"),
                    detail: .dose(dose)
                )
            }
            if rows.isEmpty {
                Text(upcomingEmpty).foregroundStyle(.secondary)
            } else {
                doseTable(rows, reference: true)
            }
        } header: {
            Text(t("未关联／待确认", "Unlinked · Confirm with clinic"))
        } footer: {
            Text(t("未关联不代表没打。参考日期不是预约，补种、替换或调整请向门诊核实。",
                   "Unlinked does not mean unvaccinated. Reference dates are not appointments. Confirm catch-up, substitutions, and timing with your clinic."))
        }
        .themedSection()
    }

    private func doseCell(_ dose: VaccinePlannedDose) -> String {
        if dose.isStartingAgeOnly {
            return t("\(dose.referenceAgeMonths) 月龄起", "From \(dose.referenceAgeMonths) mo")
        }
        let age = dose.referenceAgeMonths == 0 ? t("出生", "Birth") :
            t("\(dose.referenceAgeMonths) 月龄", "\(dose.referenceAgeMonths) mo")
        return t("第 \(dose.doseNumber) 剂", "Dose \(dose.doseNumber)") + "\n" + age
    }

    private func tableDate(_ date: Date?, reference: Bool) -> String {
        guard let date else { return t("未记录", "Not recorded") }
        let day = date.formatted(.dateTime.year().month(.defaultDigits).day().locale(locale))
        guard !reference else { return day }
        return day + "\n" + date.formatted(.dateTime.hour().minute().locale(locale))
    }

    private func tableHeading(_ column: TableColumn, reference: Bool) -> String {
        switch column {
        case .date: return reference ? t("参考日期", "Reference date") : t("接种时间", "Vaccinated at")
        case .vaccine: return t("疫苗", "Vaccine")
        case .dose: return reference ? t("剂次／月龄", "Dose / age") : t("关联剂次", "Linked dose")
        case .funding: return reference ? t("费用类别", "Funding") : t("费用参考", "Funding ref.")
        case .status: return t("状态", "Status")
        }
    }

    private func columnWidth(_ column: TableColumn, reference: Bool) -> CGFloat {
        let base: CGFloat
        switch (column, language) {
        case (.date, .zh): base = 82
        case (.date, .en): base = reference ? 96 : 100
        case (.vaccine, .zh): base = 100
        case (.vaccine, .en): base = 132
        case (.dose, .zh): base = 67
        case (.dose, .en): base = 80
        case (.funding, .zh): base = 62
        case (.funding, .en): base = 92
        case (.status, .zh): base = 70
        case (.status, .en): base = 92
        }
        return base * columnScale
    }

    private func tableCell(_ text: String, _ column: TableColumn, reference: Bool, heading: Bool = false) -> some View {
        Text(text)
            .font(heading ? .caption.weight(.semibold) : (column == .vaccine ? .footnote.weight(.semibold) : .footnote))
            .foregroundStyle(heading || column == .funding ? theme.secondary : theme.primary)
            .monospacedDigit()
            .fixedSize(horizontal: false, vertical: true)
            .frame(width: columnWidth(column, reference: reference), alignment: .leading)
    }

    private func sortedRows(_ rows: [TableRow]) -> [TableRow] {
        rows.sorted { lhs, rhs in
            switch (lhs.date, rhs.date) {
            case (let left?, let right?) where left != right:
                return ascendingDate ? left < right : left > right
            case (_?, nil): return true
            case (nil, _?): return false
            default: return lhs.id < rhs.id
            }
        }
    }

    private func doseTable(_ rows: [TableRow], reference: Bool) -> some View {
        VStack(alignment: .leading, spacing: 0) {
            HStack(spacing: 5) {
                Image(systemName: "arrow.left.and.right").accessibilityHidden(true)
                Text(t("左右滑动看全部字段", "Swipe for all columns"))
            }
            .font(.caption)
            .foregroundStyle(theme.secondary)
            .padding(.horizontal, 12)
            .padding(.vertical, 8)

            ScrollView(.horizontal) {
                VStack(alignment: .leading, spacing: 0) {
                    tableHeader(reference: reference)
                    ForEach(sortedRows(rows)) { row in
                        Divider()
                        tableRow(row, reference: reference)
                    }
                }
                .fixedSize(horizontal: true, vertical: false)
            }
            .scrollIndicators(.visible)
            .accessibilityIdentifier(reference ? "vaccine-reference-table" : "vaccine-recorded-table")
        }
        .listRowInsets(EdgeInsets())
    }

    private func tableHeader(reference: Bool) -> some View {
        HStack(spacing: 8) {
            Button {
                ascendingDate.toggle()
            } label: {
                HStack(spacing: 3) {
                    Text(tableHeading(.date, reference: reference))
                    Image(systemName: ascendingDate ? "arrow.up" : "arrow.down")
                        .font(.caption2.weight(.bold))
                        .accessibilityHidden(true)
                }
                .font(.caption.weight(.semibold))
                .foregroundStyle(theme.accent)
                .fixedSize(horizontal: false, vertical: true)
                .frame(width: columnWidth(.date, reference: reference), alignment: .leading)
                .frame(minHeight: 44)
                .contentShape(Rectangle())
            }
            .buttonStyle(.plain)
            .accessibilityValue(ascendingDate ? t("从早到晚", "Oldest first") : t("从晚到早", "Newest first"))
            .accessibilityHint(t("点按切换排序方向", "Double-tap to reverse sorting"))
            .accessibilityIdentifier("vaccine-sort-date")
            ForEach(TableColumn.allCases.dropFirst()) { column in
                tableCell(tableHeading(column, reference: reference), column, reference: reference, heading: true)
                    .accessibilityAddTraits(.isHeader)
                    .accessibilityIdentifier("vaccine-column-\(column.rawValue)")
            }
            Color.clear.frame(width: 8, height: 1).accessibilityHidden(true)
        }
        .padding(.horizontal, 12)
        .background(theme.raised)
    }

    private func tableRow(_ row: TableRow, reference: Bool) -> some View {
        let date = tableDate(row.date, reference: reference)
        return Button {
            detail = row.detail
        } label: {
            HStack(alignment: .center, spacing: 8) {
                tableCell(date, .date, reference: reference)
                tableCell(row.vaccine, .vaccine, reference: reference)
                tableCell(row.dose, .dose, reference: reference)
                tableCell(row.funding, .funding, reference: reference)
                tableCell(row.status, .status, reference: reference)
                chevron.frame(width: 8)
            }
            .padding(.horizontal, 12)
            .padding(.vertical, 7)
            .frame(minHeight: 48)
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .accessibilityLabel(Text(row.vaccine))
        .accessibilityHint(t("打开接种详情", "Opens vaccination details"))
        .accessibilityValue(Text([
            "\(tableHeading(.date, reference: reference)): \(date)",
            "\(tableHeading(.dose, reference: reference)): \(row.dose)",
            "\(tableHeading(.funding, reference: reference)): \(row.funding)",
            "\(tableHeading(.status, reference: reference)): \(row.status)"
        ].joined(separator: " · ").replacingOccurrences(of: "\n", with: " ")))
        .accessibilityIdentifier(row.identifier)
    }

    private func shortFunding(_ funding: VaccineFunding) -> String {
        switch funding {
        case .nationalProgram: return t("免疫规划", "National program")
        case .usuallySelfPay: return t("通常自费", "Usually self-paid")
        }
    }

    private var upcomingEmpty: String {
        if outsideChina { return t("可在「疫苗说明」查看中国大陆资料。", "See Guide for mainland China references.") }
        if baby.birthDate.map({ $0 <= .now }) != true {
            return t("填写宝宝出生日期后显示。", "Add your baby's date of birth to see reference doses.")
        }
        return t("没有未关联记录的参考剂次。", "No unlinked reference doses.")
    }

    private var recordedSection: some View {
        Section {
            if events.isEmpty {
                Text(t("暂无接种记录", "No vaccinations recorded")).foregroundStyle(.secondary)
            } else {
                let knownDoses = knownLinkedDoses()
                let rows = events.map { record in
                    let id = record.vaccineDoseID
                    let dose = id.flatMap { knownDoses[$0] }
                    let missing = t("未记录", "Not recorded")
                    return TableRow(
                        id: record.objectID.uriRepresentation().absoluteString,
                        identifier: "vaccine-record",
                        date: record.startDate,
                        vaccine: recordName(record),
                        dose: dose.map { t("第 \($0.doseNumber) 剂", "Dose \($0.doseNumber)") } ?? missing,
                        funding: dose.map { shortFunding($0.entry.funding) } ?? missing,
                        status: dose != nil ? t("已关联", "Linked") :
                            (id == nil ? t("未关联", "Unlinked") : t("待核验", "Unverified")),
                        detail: .record(record)
                    )
                }
                doseTable(rows, reference: false)
            }
        } header: {
            Text(t("已记录的实际接种", "Actual vaccination records"))
        } footer: {
            Text(t("接种时间来自实际记录；费用类别仅为已关联疫苗的资料参考，不代表实付费用。这不是官方接种证明。",
                   "Times come from saved records. Funding is a reference for the linked vaccine, not a payment amount. This is not an official vaccination certificate."))
        }
        .themedSection()
    }

    private var guideSection: some View {
        Section {
            ForEach(catalog.entries, id: \.id) { entry in
                row(entry.name(in: locale), subtitle: nil, badge: shortFunding(entry.funding)) { detail = .guide(entry) }
                    .accessibilityIdentifier("vaccine-guide-\(entry.id)")
            }
        } header: {
            Text(t("疫苗与接种选项", "Vaccines and options"))
        }
        .themedSection()
    }

    private func row(_ title: String, subtitle: String?, badge: String?, action: @escaping () -> Void) -> some View {
        Button(action: action) {
            ViewThatFits(in: .horizontal) {
                HStack(spacing: 10) {
                    rowText(title, subtitle)
                    Spacer(minLength: 8)
                    if let badge { badgeLabel(badge) }
                    chevron
                }
                VStack(alignment: .leading, spacing: 8) {
                    HStack {
                        rowText(title, subtitle)
                        Spacer(minLength: 8)
                        chevron
                    }
                    if let badge { badgeLabel(badge) }
                }
            }
            .padding(.vertical, 4)
            .frame(maxWidth: .infinity, minHeight: 44, alignment: .leading)
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .accessibilityElement(children: .combine)
    }

    private func rowText(_ title: String, _ subtitle: String?) -> some View {
        VStack(alignment: .leading, spacing: 4) {
            Text(title).font(.headline).fixedSize(horizontal: false, vertical: true)
            if let subtitle { Text(subtitle).font(.subheadline).foregroundStyle(.secondary) }
        }
    }

    private func badgeLabel(_ title: String) -> some View {
        Text(title)
            .font(.caption.weight(.semibold))
            .padding(.horizontal, 8)
            .padding(.vertical, 4)
            .background(.quaternary, in: Capsule())
            .fixedSize(horizontal: true, vertical: false)
    }

    private var chevron: some View {
        Image(systemName: "chevron.right")
            .font(.footnote.weight(.semibold))
            .foregroundStyle(.secondary)
            .accessibilityHidden(true)
    }

    private func dateLabel(_ date: Date) -> String {
        date.formatted(.dateTime.year().month().day().locale(locale))
    }

    private func recordName(_ record: LogEvent) -> String {
        let name = record.activityName.trimmingCharacters(in: .whitespacesAndNewlines)
        return name.isEmpty ? t("疫苗接种", "Vaccination") : name
    }

    private func doseSubtitle(_ dose: VaccinePlannedDose) -> String {
        let date = dateLabel(dose.referenceDate)
        if dose.isStartingAgeOnly {
            return t("\(dose.referenceAgeMonths) 月龄起 · 参考 \(date)",
                     "Starts at \(dose.referenceAgeMonths) months · Reference \(date)")
        }
        return t("第 \(dose.doseNumber) 剂 · 参考 \(date)", "Dose \(dose.doseNumber) · Reference \(date)")
    }

    private func sourceLink(_ source: VaccineSource) -> some View {
        Link(destination: source.url) {
            HStack {
                rowText(source.title, source.versionNote)
                Spacer(minLength: 8)
                Image(systemName: "arrow.up.right").accessibilityHidden(true)
            }
            .frame(minHeight: 44)
        }
    }

    private func detailSheet(_ item: VaccineDetail) -> some View {
        NavigationStack {
            List {
                switch item {
                case .dose(let dose):
                    Section {
                        rowText(dose.entry.name(in: locale), doseSubtitle(dose))
                        if !dose.isStartingAgeOnly {
                            Button(t("记录为已接种", "Record vaccination")) {
                                editorAction = .add(dose)
                                detail = nil
                            }
                            .accessibilityIdentifier("vaccine-record-dose")
                        }
                    } footer: {
                        if dose.isStartingAgeOnly {
                            Text(t("仅显示共同起始月龄。具体产品和后续剂次由门诊确认。实际接种可在面板右上角添加。",
                                   "This is the shared starting age only. Confirm the product and remaining doses with your clinic. Use + in the panel to record an actual vaccination."))
                        } else {
                            Text(t("仅在实际接种后录入。参考日期不会自动成为接种日期。",
                                   "Record only after actual vaccination. The reference date is not used as an actual date."))
                        }
                    }
                    .themedSection()
                    details(dose.entry)
                    if !dose.isStartingAgeOnly, onLink != nil, !unlinkedRecords.isEmpty {
                        Section {
                            ForEach(unlinkedRecords, id: \.objectID) { record in
                                row(recordName(record), subtitle: record.startDate.map(dateLabel), badge: nil) {
                                    editorAction = .link(record, dose)
                                    detail = nil
                                }
                            }
                        } header: {
                            Text(t("关联已有接种记录", "Link an existing record"))
                        } footer: {
                            Text(t("仅选择接种证上确认为同一剂次的记录。", "Only choose a record confirmed to be the same dose on the vaccination certificate."))
                        }
                        .themedSection()
                    }
                case .record(let record):
                    Section {
                        rowText(recordName(record), record.startDate.map(dateLabel))
                        if let notes = record.notes, !notes.isEmpty { Text(notes) }
                        Button(t("编辑接种记录", "Edit vaccination record")) {
                            editorAction = .edit(record)
                            detail = nil
                        }
                        .accessibilityIdentifier("vaccine-edit-record")
                    }
                    .themedSection()
                    if let id = record.vaccineDoseID,
                       let entry = linkedEntry(id) {
                        details(entry)
                    } else {
                        Section {
                            Text(t("没有可核验的剂次关联，请在「疫苗说明」查阅资料。", "No verified dose link. See Guide for reference information."))
                                .foregroundStyle(.secondary)
                        }
                        .themedSection()
                    }
                case .guide(let entry):
                    Section { Text(entry.name(in: locale)).font(.headline) }.themedSection()
                    details(entry)
                }
            }
            .themedList()
            .themedForeground()
            .navigationTitle(t("疫苗详情", "Vaccine details"))
            .navigationBarTitleDisplayMode(.inline)
            .systemBarChrome()
            .toolbar {
                ToolbarItem(placement: .cancellationAction) {
                    Button(t("关闭", "Close")) { detail = nil }
                }
            }
        }
    }

    private func knownLinkedDoses() -> [String: VaccinePlannedDose] {
        var known: [String: VaccinePlannedDose] = [:]
        for city in [coverage] + VaccineCity.allCases.filter({ $0 != coverage }) {
            let doses = VaccineCatalog(city: city).plannedDoses(birthDate: Date(timeIntervalSince1970: 0))
            for dose in doses where !dose.isStartingAgeOnly && known[dose.id] == nil {
                known[dose.id] = dose
            }
        }
        return known
    }

    private func linkedEntry(_ id: String) -> VaccineEntry? {
        knownLinkedDoses()[id]?.entry
    }

    private func openEditorAfterDetail() {
        let action = editorAction
        editorAction = nil
        switch action {
        case .add(let dose): onAdd(dose)
        case .edit(let record): onEdit(record)
        case .link(let record, let dose): onLink?(record, dose)
        case nil: break
        }
    }

    private func details(_ entry: VaccineEntry) -> some View {
        Section {
            LabeledContent(t("费用类别", "Funding"), value: entry.funding.displayName(in: locale))
            VStack(alignment: .leading, spacing: 6) {
                Text(t("预防作用", "What it protects against")).font(.headline)
                Text(entry.purpose(in: locale))
            }
            VStack(alignment: .leading, spacing: 6) {
                Text(t("替代与接种条件", "Alternatives and conditions")).font(.headline)
                Text(entry.alternateNote ?? t("免费项目替代：暂无已核实依据。", "Substituting a national program dose: no verified information."))
            }
            sourceLink(entry.source)
            if let alternateSource = entry.alternateSource, alternateSource.id != entry.source.id {
                sourceLink(alternateSource)
            }
        } footer: {
            Text(t("实际费用、适用年龄、可替代剂次和供应情况以接种门诊及产品说明为准。",
                   "Confirm cost, age eligibility, substitutable doses, and availability with your clinic and the product information."))
        }
        .themedSection()
    }

    private func showCityEditor() {
        cityDraft = selectedCity
        locator.cancel()
        editingCity = true
    }

    private func selectManually(_ name: String, outside: Bool = false) {
        locator.cancel()
        selectedCity = String(name.trimmingCharacters(in: .whitespacesAndNewlines).prefix(60))
        outsideChina = outside
        hasCityPreference = true
        editingCity = false
    }

    @ViewBuilder
    private var currentCityControls: some View {
        Button {
            locator.locate()
        } label: {
            HStack {
                Label(t("使用当前城市", "Use current city"), systemImage: "location")
                Spacer()
                if locator.busy { ProgressView() }
            }
            .frame(minHeight: 44)
        }
        .buttonStyle(.borderless)
        .disabled(locator.busy)
        .accessibilityIdentifier("vaccine-locate-city")
        if let failure = locator.failure {
            Text(failure == .denied
                 ? t("未授权定位，仍可手动选择。", "Location is not authorized. You can choose a city manually.")
                 : t("暂时无法获取城市，请手动选择。", "Could not determine your city. Please choose one manually."))
            .foregroundStyle(.secondary)
        }
    }

    private var citySheet: some View {
        NavigationStack {
            List {
                Section {
                    currentCityControls
                } footer: {
                    Text(t("通过 Apple 定位服务获取城市，App 只保存城市，不保存经纬度。",
                           "Apple location services resolve the city. The app saves only the city, not coordinates."))
                }
                .themedSection()

                Section {
                    Button(cityName(.hangzhou)) { selectManually("杭州") }
                        .accessibilityIdentifier("vaccine-city-hangzhou")
                    Button(cityName(.dongguan)) { selectManually("东莞") }
                        .accessibilityIdentifier("vaccine-city-dongguan")
                    Button(cityName(.national)) { selectManually("") }
                    Button(t("中国大陆以外", "Outside mainland China")) {
                        selectManually(t("中国大陆以外", "Outside mainland China"), outside: true)
                    }
                } header: {
                    Text(t("手动选择", "Choose manually"))
                }
                .themedSection()

                Section {
                    TextField(t("输入中国大陆城市", "Enter a mainland China city"), text: $cityDraft)
                        .accessibilityIdentifier("vaccine-city-input")
                        .submitLabel(.done)
                        .onSubmit(saveDraftCity)
                    Button(t("保存城市", "Save city"), action: saveDraftCity)
                        .disabled(cityDraft.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty)
                        .accessibilityIdentifier("vaccine-city-save")
                } footer: {
                    Text(t("目前收录杭州、东莞。其他中国大陆城市显示全国参考，不推断当地政策。",
                           "Local sources cover Hangzhou and Dongguan. Other mainland cities show the national reference only."))
                }
                .themedSection()
            }
            .themedList()
            .themedForeground()
            .navigationTitle(t("接种城市", "Vaccination city"))
            .navigationBarTitleDisplayMode(.inline)
            .systemBarChrome()
            .toolbar {
                ToolbarItem(placement: .cancellationAction) {
                    Button(t("取消", "Cancel")) { editingCity = false }
                }
            }
        }
    }

    private func saveDraftCity() {
        let city = cityDraft.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !city.isEmpty else { return }
        selectManually(city)
    }
}

private final class VaccineCityLocator: NSObject, ObservableObject, CLLocationManagerDelegate {
    struct Result: Equatable {
        let city: String
        let outsideChina: Bool
    }

    enum Failure: Equatable { case denied, unavailable }

    @Published private(set) var result: Result?
    @Published private(set) var failure: Failure?
    @Published private(set) var busy = false

    private var manager: CLLocationManager?
    private var geocoder: CLGeocoder?
    private var requestedFix = false

    @discardableResult
    func locate(authorizedOnly: Bool = false) -> Bool {
        cancel()
        let manager = CLLocationManager()
        if authorizedOnly,
           manager.authorizationStatus != .authorizedWhenInUse,
           manager.authorizationStatus != .authorizedAlways {
            return false
        }
        manager.desiredAccuracy = kCLLocationAccuracyThreeKilometers
        self.manager = manager
        busy = true
        manager.delegate = self
        switch manager.authorizationStatus {
        case .notDetermined: manager.requestWhenInUseAuthorization()
        default: updateAuthorization(manager)
        }
        return true
    }

    func cancel() {
        manager?.delegate = nil
        manager?.stopUpdatingLocation()
        manager = nil
        geocoder?.cancelGeocode()
        geocoder = nil
        requestedFix = false
        busy = false
        failure = nil
        result = nil
    }

    func locationManagerDidChangeAuthorization(_ manager: CLLocationManager) {
        updateAuthorization(manager)
    }

    private func updateAuthorization(_ manager: CLLocationManager) {
        guard self.manager === manager, busy else { return }
        switch manager.authorizationStatus {
        case .authorizedWhenInUse, .authorizedAlways:
            guard !requestedFix else { return }
            requestedFix = true
            manager.requestLocation()
        case .denied, .restricted:
            fail(.denied)
        case .notDetermined:
            break
        @unknown default:
            fail(.unavailable)
        }
    }

    func locationManager(_ manager: CLLocationManager, didUpdateLocations locations: [CLLocation]) {
        guard self.manager === manager, busy, geocoder == nil else { return }
        guard let fix = locations.last, fix.horizontalAccuracy >= 0 else {
            fail(.unavailable)
            return
        }
        let geocoder = CLGeocoder()
        self.geocoder = geocoder
        geocoder.reverseGeocodeLocation(fix, preferredLocale: Locale(identifier: "zh_CN")) { [weak self, weak manager] placemarks, _ in
            guard let self, let manager, self.manager === manager, self.busy else { return }
            guard let placemark = placemarks?.first,
                  let country = placemark.isoCountryCode,
                  let city = placemark.locality ?? (country == "CN" ? placemark.administrativeArea.flatMap(Self.municipality) : nil),
                  !city.isEmpty else {
                self.fail(.unavailable)
                return
            }
            self.cancel()
            self.result = Result(city: String(city.prefix(60)), outsideChina: country != "CN")
        }
    }

    private static func municipality(_ area: String) -> String? {
        let normalized = area.hasSuffix("市") ? String(area.dropLast()) : area
        return ["北京", "上海", "天津", "重庆"].contains(normalized) ? normalized : nil
    }

    func locationManager(_ manager: CLLocationManager, didFailWithError error: Error) {
        guard self.manager === manager else { return }
        fail(.unavailable)
    }

    private func fail(_ reason: Failure) {
        cancel()
        failure = reason
    }
}
