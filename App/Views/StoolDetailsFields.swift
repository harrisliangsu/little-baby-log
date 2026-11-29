import SwiftUI
import BabyLogKit

/// Observed attributes only, with no preselection. A second tap clears a selection.
struct StoolDetailsFields: View {
    @Binding var detail: StoolDetail
    var language: ResolvedLanguage

    var body: some View {
        VStack(alignment: .leading, spacing: 16) {
            choices(language == .zh ? "大便颜色" : "Color", StoolDetail.Shade.allCases,
                    selection: $detail.shade, id: "stool-color",
                    label: { $0.label(language) }, swatch: { color(for: $0) })
            choices(language == .zh ? "大便量" : "Amount", StoolDetail.Amount.allCases,
                    selection: $detail.amount, id: "stool-amount", label: { $0.label(language) })
            choices(language == .zh ? "大便性状" : "Texture", StoolDetail.Texture.allCases,
                    selection: $detail.texture, id: "stool-texture", label: { $0.label(language) })
        }
        .padding(.vertical, 4)
        .accessibilityIdentifier("stool-details")
    }

    private func choices<Value: RawRepresentable & Hashable>(
        _ title: String, _ values: [Value], selection: Binding<Value?>, id: String,
        label: @escaping (Value) -> String, swatch: @escaping (Value) -> Color? = { _ in nil }
    ) -> some View where Value.RawValue == String {
        VStack(alignment: .leading, spacing: 6) {
            Text(title)
                .font(.subheadline.weight(.semibold))
                .accessibilityAddTraits(.isHeader)
            LazyVGrid(columns: [GridItem(.adaptive(minimum: 100), spacing: 8)], spacing: 8) {
                ForEach(values, id: \.self) { value in
                    let isSelected = selection.wrappedValue == value
                    Button {
                        selection.wrappedValue = isSelected ? nil : value
                    } label: {
                        HStack(spacing: 5) {
                            if let color = swatch(value) {
                                Circle()
                                    .fill(color)
                                    .overlay(Circle().strokeBorder(.secondary, lineWidth: 1))
                                    .frame(width: 15, height: 15)
                                    .accessibilityHidden(true)
                            }
                            Text(label(value))
                                .fixedSize(horizontal: false, vertical: true)
                            if isSelected {
                                Image(systemName: "checkmark")
                                    .font(.caption.weight(.semibold))
                                    .accessibilityHidden(true)
                            }
                        }
                        .frame(maxWidth: .infinity, minHeight: 44)
                        .contentShape(Rectangle())
                    }
                    .buttonStyle(.bordered)
                    .accessibilityAddTraits(isSelected ? [.isSelected] : [])
                    .accessibilityIdentifier("\(id)-\(value.rawValue)")
                }
            }
        }
    }

    private func color(for shade: StoolDetail.Shade) -> Color {
        switch shade {
        case .black: return .black
        case .yellow: return .yellow
        case .green: return .green
        case .brown: return .brown
        case .red: return .red
        case .white: return .white
        }
    }
}

struct DiaperCompanionFields: View {
    var kind: DiaperKind
    @Binding var choices: DiaperCompanions
    var language: ResolvedLanguage

    var body: some View {
        VStack(alignment: .leading, spacing: 4) {
            ForEach(DiaperCompanions.offered(for: kind)) { choice in
                Toggle(isOn: binding(choice)) {
                    Text(label(choice))
                }
                .frame(minHeight: 44)
                .accessibilityIdentifier("diaper-companion-\(choice.rawValue)")
            }
        }
    }

    private func binding(_ choice: DiaperCompanions.Choice) -> Binding<Bool> {
        Binding(get: { choices.includes(choice, for: kind) },
                set: { choices.set(choice, included: $0, for: kind) })
    }

    private func label(_ choice: DiaperCompanions.Choice) -> String {
        switch choice {
        case .pee: return language == .zh ? "同时添加一条小便记录" : "Also log pee"
        case .poop: return language == .zh ? "同时添加一条大便记录" : "Also log poop"
        case .change: return language == .zh ? "同时添加一条换尿布记录" : "Also log a diaper change"
        }
    }
}
