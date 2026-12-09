import SwiftUI
import BabyLogKit

struct RecordEndTimeRow: View {
    let end: Date?
    var identifier = "add-record-end"
    var supportingValue: String? = nil
    let onTap: () -> Void

    @Environment(\.uiLanguage) private var language

    var body: some View {
        Button(action: onTap) {
            HStack(spacing: 8) {
                Label(end == nil ? (language == .zh ? "添加结束时间" : "Add end time") : UICopy.t(.end, language),
                      systemImage: "clock")
                Spacer(minLength: 8)
                if let end {
                    VStack(alignment: .trailing, spacing: 2) {
                        Text(end, format: .dateTime.month().day().hour().minute())
                        if let supportingValue {
                            Text(supportingValue).font(.footnote)
                        }
                    }
                    .monospacedDigit()
                    .foregroundStyle(.secondary)
                    .multilineTextAlignment(.trailing)
                }
                Image(systemName: "chevron.right").font(.caption).foregroundStyle(.secondary)
            }
            .frame(minHeight: 44)
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .accessibilityIdentifier(identifier)
    }
}

struct RecordEndTimeSheet: View {
    let start: Date
    let end: Date?
    let apply: (Date?) -> Void

    @State private var selection: Date
    @Environment(\.dismiss) private var dismiss
    @Environment(\.uiLanguage) private var language

    init(start: Date, end: Date?, apply: @escaping (Date?) -> Void) {
        self.start = start
        self.end = end
        self.apply = apply
        _selection = State(initialValue: max(start, end ?? max(.now, start.addingTimeInterval(60))))
    }

    var body: some View {
        NavigationStack {
            Form {
                Section {
                    DatePicker(UICopy.t(.end, language), selection: $selection, in: start...)
                        .datePickerStyle(.wheel)
                        .labelsHidden()
                        .accessibilityIdentifier("record-end-time-picker")
                    if end != nil {
                        Button(language == .zh ? "移除结束时间" : "Remove end time", role: .destructive) {
                            apply(nil)
                            dismiss()
                        }
                        .accessibilityIdentifier("remove-record-end")
                    }
                }
                .themedSection()
            }
            .themedList()
            .systemBarChrome()
            .navigationTitle(UICopy.t(.end, language))
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .cancellationAction) {
                    Button(UICopy.t(.cancel, language)) { dismiss() }
                        .accessibilityIdentifier("record-end-cancel")
                }
                ToolbarItem(placement: .confirmationAction) {
                    Button(UICopy.t(.done, language)) { apply(selection); dismiss() }
                        .accessibilityIdentifier("record-end-done")
                }
            }
        }
    }
}

struct RecordNoteSheet: View {
    let apply: (String) -> Void
    private let initialNote: String
    @State private var note: String
    @Environment(\.dismiss) private var dismiss
    @Environment(\.uiLanguage) private var language

    init(note: String, apply: @escaping (String) -> Void) {
        self.apply = apply
        self.initialNote = note
        _note = State(initialValue: note)
    }

    var body: some View {
        NavigationStack {
            Form {
                Section {
                    TextField(language == .zh ? "备注" : "Note", text: $note, axis: .vertical)
                        .lineLimit(4...10)
                        .accessibilityIdentifier("record-notes")
                }
                .themedSection()
            }
            .themedList()
            .systemBarChrome()
            .navigationTitle(language == .zh ? "备注" : "Note")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .cancellationAction) {
                    Button(UICopy.t(.cancel, language)) { dismiss() }
                }
                ToolbarItem(placement: .confirmationAction) {
                    Button(UICopy.t(.done, language)) { apply(note); dismiss() }
                        .accessibilityIdentifier("record-notes-done")
                }
            }
        }
        .interactiveDismissDisabled(note != initialNote)
    }
}

/// This catalog is just name shortcuts for record keeping. It never supplies a dosage.
struct RecordNameSheet: View {
    enum Kind { case food, medicine }
    let kind: Kind
    let recent: [String]
    var remove: (() -> Void)?
    let apply: (String, Double?) -> Void

    @State private var name: String
    @State private var spoonText: String
    @Environment(\.dismiss) private var dismiss
    @Environment(\.uiLanguage) private var language
    @Environment(\.locale) private var locale

    init(kind: Kind, name: String, spoons: Double? = nil, recent: [String],
         remove: (() -> Void)? = nil, apply: @escaping (String, Double?) -> Void) {
        self.kind = kind
        self.recent = recent
        self.remove = remove
        self.apply = apply
        _name = State(initialValue: name)
        _spoonText = State(initialValue: spoons.map { $0.formatted(.number.grouping(.never)) } ?? "")
    }

    private var title: String {
        kind == .food ? copy("食物", "Food") : copy("药品", "Medication")
    }

    private var cleanName: String { name.trimmingCharacters(in: .whitespacesAndNewlines) }

    private var defaults: [String] {
        guard kind == .food else { return [] }
        let choices = language == .zh ? ["米糊", "南瓜泥", "苹果泥", "香蕉泥", "土豆泥"]
            : ["Rice cereal", "Pumpkin purée", "Apple purée", "Banana purée", "Potato purée"]
        return choices.filter { candidate in !recent.contains { $0.compare(candidate, options: .caseInsensitive) == .orderedSame } }
    }

    private var spoons: Double? {
        let raw = spoonText.trimmingCharacters(in: .whitespacesAndNewlines)
        let separator = locale.decimalSeparator ?? "."
        guard let value = Double(raw.replacingOccurrences(of: separator, with: ".")),
              value.isFinite, value >= 0 else { return nil }
        return value
    }

    var body: some View {
        NavigationStack {
            Form {
                Section {
                    TextField(copy("输入名称", "Enter a name"), text: $name)
                        .textInputAutocapitalization(.words)
                        .accessibilityIdentifier("record-name-entry")
                    if kind == .food {
                        TextField(copy("勺数（选填）", "Spoons (optional)"), text: $spoonText)
                            .keyboardType(.decimalPad)
                            .accessibilityIdentifier("record-name-spoons")
                    }
                }
                .themedSection()
                if !recent.isEmpty {
                    Section(copy("最近用过", "Recent")) { options(recent, prefix: "recent") }
                        .themedSection()
                }
                if !defaults.isEmpty {
                    Section(copy("常见食物", "Common foods")) { options(defaults, prefix: "common") }
                        .themedSection()
                }
                if let remove {
                    Section {
                        Button(copy("移除食物", "Remove food"), role: .destructive) { remove(); dismiss() }
                            .accessibilityIdentifier("record-name-remove")
                    }
                    .themedSection()
                }
            }
            .themedList()
            .systemBarChrome()
            .scrollDismissesKeyboard(.interactively)
            .navigationTitle(title)
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .cancellationAction) {
                    Button(UICopy.t(.cancel, language)) { dismiss() }
                        .accessibilityIdentifier("record-name-cancel")
                }
                ToolbarItem(placement: .confirmationAction) {
                    Button(UICopy.t(.done, language)) { apply(cleanName, spoons); dismiss() }
                        .disabled(cleanName.isEmpty || (!spoonText.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty && spoons == nil))
                        .accessibilityIdentifier("record-name-done")
                }
            }
        }
    }

    private func options(_ names: [String], prefix: String) -> some View {
        ForEach(Array(names.enumerated()), id: \.offset) { index, option in
            Button {
                name = option
            } label: {
                HStack {
                    Text(option).foregroundStyle(.primary)
                    Spacer()
                    if cleanName == option {
                        Image(systemName: "checkmark")
                    }
                }
                .frame(minHeight: 36)
                .contentShape(Rectangle())
            }
            .buttonStyle(.plain)
            .accessibilityIdentifier("record-name-\(prefix)-\(index)")
            .accessibilityAddTraits(cleanName == option ? .isSelected : [])
        }
    }

    private func copy(_ zh: String, _ en: String) -> String { language == .zh ? zh : en }
}
