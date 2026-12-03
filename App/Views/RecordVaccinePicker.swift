import BabyLogKit
import CoreData
import SwiftUI

/// Bridges the panel's saved city and this baby's records to a *suggested* draft,
/// never to a saved record. The existing isolated Save still guards duplicate dose IDs.
enum VaccineRecordChoices {
    static func next(for baby: Baby, events: [LogEvent], language: ResolvedLanguage) -> (name: String, doseID: String)? {
        let ids = Set(events.filter { $0.kind == .vaccine && $0.baby?.objectID == baby.objectID }.compactMap(\.vaccineDoseID))
        let defaults = UserDefaults.standard
        let doses = VaccineRecordOptions.doses(cityName: defaults.string(forKey: "vaccine.panel.city") ?? "",
                                               outsideChina: defaults.bool(forKey: "vaccine.panel.outsideChina"),
                                               birthDate: baby.birthDate, recordedIDs: ids)
        guard let next = doses.first else { return nil }
        return (next.entry.name(in: locale(language)), next.id)
    }

    static func label(name: String, doseID: String?, language: ResolvedLanguage) -> String {
        guard let doseID, let number = doseNumbers[doseID] else { return name }
        return name + (language == .zh ? " · 第 \(number) 剂" : " · Dose \(number)")
    }

    static func locale(_ language: ResolvedLanguage) -> Locale {
        Locale(identifier: language == .zh ? "zh-Hans" : "en")
    }

    private static let doseNumbers: [String: Int] = {
        var numbers: [String: Int] = [:]
        for city in VaccineCity.allCases {
            for dose in VaccineCatalog(city: city).plannedDoses(birthDate: Date(timeIntervalSince1970: 0))
                where !dose.isStartingAgeOnly {
                numbers[dose.id] = dose.doseNumber
            }
        }
        return numbers
    }()
}

struct RecordVaccinePicker: View {
    @ObservedObject var baby: Baby
    let initialName: String
    let initialDoseID: String?
    let onChoose: (String, String?) -> Void

    @Environment(\.dismiss) private var dismiss
    @Environment(\.uiLanguage) private var language
    @Environment(\.appTheme) private var theme
    @FetchRequest private var events: FetchedResults<LogEvent>
    @AppStorage("vaccine.panel.city") private var cityName = ""
    @AppStorage("vaccine.panel.outsideChina") private var outsideChina = false
    @State private var search = ""

    init(baby: Baby, initialName: String, initialDoseID: String?, onChoose: @escaping (String, String?) -> Void) {
        _baby = ObservedObject(wrappedValue: baby)
        _events = FetchRequest(fetchRequest: LogEvent.requestAll(baby: baby, kinds: [.vaccine]))
        self.initialName = initialName
        self.initialDoseID = initialDoseID
        self.onChoose = onChoose
    }

    private func t(_ zh: String, _ en: String) -> String { language == .zh ? zh : en }
    private var locale: Locale { VaccineRecordChoices.locale(language) }
    private var city: VaccineCity { VaccineRecordOptions.coverage(cityName: cityName, outsideChina: outsideChina) }
    private func choose(_ name: String, _ id: String?) {
        onChoose(name, id)
        dismiss()
    }

    private func matches(_ value: String) -> Bool {
        let query = search.trimmingCharacters(in: .whitespacesAndNewlines)
        return query.isEmpty || value.localizedCaseInsensitiveContains(query)
    }

    var body: some View {
        let dates = VaccineRecordOptions.doses(cityName: cityName, outsideChina: outsideChina,
                                              birthDate: baby.birthDate, recordedIDs: Set(events.compactMap(\.vaccineDoseID)),
                                              preserving: initialDoseID)
        let doses = dates.filter {
            matches(VaccineRecordChoices.label(name: $0.entry.name(in: locale), doseID: $0.id, language: language))
        }
        NavigationStack {
            List {
                Section {
                    NavigationLink {
                        ManualVaccineName(initialName: search.isEmpty ? (initialDoseID == nil ? initialName : "") : search,
                                          onChoose: { choose($0, nil) })
                    } label: {
                        Label(t("自定义疫苗", "Custom vaccine"), systemImage: "plus")
                    }
                    .accessibilityIdentifier("vaccine-picker-custom")
                }.themedSection()

                if !doses.isEmpty {
                    Section {
                        ForEach(doses) { dose in
                            let name = dose.entry.name(in: locale)
                            Button {
                                choose(name, dose.id)
                            } label: {
                                VStack(alignment: .leading, spacing: 3) {
                                    HStack {
                                        Text(VaccineRecordChoices.label(name: name, doseID: dose.id, language: language))
                                            .foregroundStyle(theme.primary)
                                        if dose.id == initialDoseID {
                                            Image(systemName: "checkmark").foregroundStyle(theme.accent).accessibilityHidden(true)
                                        }
                                    }
                                    let day = dose.referenceDate.formatted(.dateTime.year().month().day().locale(locale))
                                    Text(t("参考 \(day)", "Reference: \(day)"))
                                        .font(.footnote).foregroundStyle(theme.secondary)
                                }
                                .frame(maxWidth: .infinity, minHeight: 44, alignment: .leading)
                                .contentShape(Rectangle())
                            }
                            .buttonStyle(.plain)
                            .accessibilityAddTraits(dose.id == initialDoseID ? .isSelected : [])
                            .accessibilityIdentifier("vaccine-picker-dose-\(dose.id)")
                        }
                    } header: {
                        Text(t("可选参考剂次", "Reference doses"))
                    } footer: {
                        Text(t("未关联不代表未接种，请按接种证选择。", "Choose from the vaccination record. Unlinked does not mean unvaccinated."))
                    }.themedSection()
                }

                let products = outsideChina ? [] : VaccineCatalog(city: city).entries.filter { matches($0.name(in: locale)) }
                if !products.isEmpty {
                    Section {
                        ForEach(products) { entry in
                            let name = entry.name(in: locale)
                            NavigationLink {
                                ManualVaccineName(initialName: name, onChoose: { choose($0, nil) })
                            } label: { Text(name) }
                            .accessibilityIdentifier("vaccine-picker-product-\(entry.id)")
                        }
                    } header: {
                        Text(t("按名称记录（不关联参考剂次）", "Record by name, without linking a dose"))
                    }.themedSection()
                }
            }
            .themedList()
            .themedForeground()
            .searchable(text: $search, prompt: t("搜索疫苗或剂次", "Search vaccine or dose"))
            .navigationTitle(t("选择疫苗", "Choose vaccine"))
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .cancellationAction) {
                    Button(t("取消", "Cancel")) { dismiss() }
                        .accessibilityIdentifier("vaccine-picker-cancel")
                }
            }
        }
    }
}

/// A manually reported product/dose is plain text, not a fabricated link to a
/// public schedule. This also allows product-dependent series and other regions.
private struct ManualVaccineName: View {
    @Environment(\.uiLanguage) private var language
    @State private var name: String
    @State private var dose = ""
    let onChoose: (String) -> Void

    init(initialName: String, onChoose: @escaping (String) -> Void) {
        // Only split a suffix previously generated by this form. Other free-text
        // names remain untouched, including translated product names and strengths.
        var initialText = initialName
        var ordinal = ""
        if let separator = initialName.range(of: " · ", options: .backwards) {
            let suffix = String(initialName[separator.upperBound...])
            let digits: String
            if suffix.hasPrefix("第 "), suffix.hasSuffix(" 剂"), suffix.count > 4 {
                digits = String(suffix.dropFirst(2).dropLast(2))
            } else if suffix.hasPrefix("Dose ") {
                digits = String(suffix.dropFirst(5))
            } else { digits = "" }
            if let number = Int(digits), number > 0, String(number) == digits {
                ordinal = digits
                initialText = String(initialName[..<separator.lowerBound])
            }
        }
        _name = State(initialValue: initialText)
        _dose = State(initialValue: ordinal)
        self.onChoose = onChoose
    }

    private var clean: String { name.trimmingCharacters(in: .whitespacesAndNewlines) }
    private var number: Int? { Int(dose).flatMap { $0 > 0 ? $0 : nil } }
    var body: some View {
        Form {
            TextField(language == .zh ? "疫苗名称" : "Vaccine name", text: $name)
                .accessibilityIdentifier("vaccine-picker-name")
            TextField(language == .zh ? "剂次（选填）" : "Dose number (optional)", text: $dose)
                .keyboardType(.numberPad)
                .accessibilityIdentifier("vaccine-picker-number")
        }
        .themedList()
        .navigationTitle(language == .zh ? "疫苗名称" : "Vaccine name")
        .navigationBarTitleDisplayMode(.inline)
        .toolbar {
            ToolbarItem(placement: .confirmationAction) {
                Button(language == .zh ? "选用" : "Use") {
                    let suffix = number.map { language == .zh ? " · 第 \($0) 剂" : " · Dose \($0)" } ?? ""
                    onChoose(clean + suffix)
                }
                .disabled(clean.isEmpty || (!dose.isEmpty && number == nil))
                .accessibilityIdentifier("vaccine-picker-use")
            }
        }
    }
}
