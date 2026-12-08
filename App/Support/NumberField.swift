import SwiftUI

/// A decimal text field backed by a String, parsed with the current locale.
///
/// `TextField(value:format:)` only commits on return and the decimal pad has no return key,
/// so this commits on every keystroke instead. Blank means 0.
struct NumberField: View {
    let title: String
    @Binding private var value: Double
    let unit: String?
    let digits: Int
    let identifier: String?
    private var displayed: Binding<String>?

    @State private var text: String
    @FocusState private var focused: Bool

    init(
        _ title: String,
        value: Binding<Double>,
        unit: String? = nil,
        digits: Int = 1,
        identifier: String? = nil,
        displayed: Binding<String>? = nil
    ) {
        self.title = title
        self._value = value
        self.unit = unit
        self.digits = digits
        self.identifier = identifier
        self.displayed = displayed
        self._text = State(initialValue: NumberField.format(value.wrappedValue, digits: digits))
    }

    var body: some View {
        HStack(spacing: 8) {
            Text(title)
            Spacer(minLength: 12)
            TextField("0", text: textBinding)
                .keyboardType(.decimalPad)
                .multilineTextAlignment(.trailing)
                .focused($focused)
                .frame(minWidth: 60)
                .font(.title3.weight(.medium))
                .accessibilityLabel(title)
                .accessibilityIdentifierIfPresent(identifier)
            if let unit {
                Text(unit)
                    .foregroundStyle(.secondary)
                    .frame(minWidth: 28, alignment: .leading)
            }
        }
        .contentShape(Rectangle())
        .onTapGesture { focused = true }
        .onChange(of: value) { _, newValue in
            if !focused { text = NumberField.format(newValue, digits: digits) }
        }
        .onAppear { displayed?.wrappedValue = text }
        .onChange(of: focused) { _, isFocused in
            if !isFocused {
                if let parsed = NumberField.parse(text), parsed != value {
                    value = parsed
                }
                text = NumberField.format(value, digits: digits)
            }
            displayed?.wrappedValue = text
        }
    }

    /// Writes the draft as the characters change, including a UI test `typeText`, not only after focus ends.
    private var textBinding: Binding<String> {
        Binding(
            get: { text },
            set: { newText in
                text = newText
                displayed?.wrappedValue = newText
                guard let parsed = NumberField.parse(newText) else { return }
                if parsed != value { value = parsed }
            }
        )
    }

    static func format(_ number: Double, digits: Int) -> String {
        guard number > 0 else { return "" }
        let formatter = NumberFormatter()
        formatter.numberStyle = .decimal
        formatter.locale = .current
        formatter.minimumFractionDigits = 0
        formatter.maximumFractionDigits = digits
        formatter.usesGroupingSeparator = false
        return formatter.string(from: NSNumber(value: number)) ?? ""
    }

    /// Blank → 0. Unparseable (e.g. a lone separator) → nil, meaning "leave the value alone".
    static func parse(_ string: String) -> Double? {
        let trimmed = string.trimmingCharacters(in: .whitespaces)
        if trimmed.isEmpty { return 0 }
        let formatter = NumberFormatter()
        formatter.numberStyle = .decimal
        formatter.locale = .current
        if let number = formatter.number(from: trimmed) {
            return max(0, number.doubleValue)
        }
        if let fallback = Double(trimmed.replacingOccurrences(of: ",", with: ".")) {
            return max(0, fallback)
        }
        return nil
    }
}

private extension View {
    @ViewBuilder
    func accessibilityIdentifierIfPresent(_ identifier: String?) -> some View {
        if let identifier, !identifier.isEmpty {
            self.accessibilityIdentifier(identifier)
        } else {
            self
        }
    }
}
