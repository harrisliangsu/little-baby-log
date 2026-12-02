import SwiftUI
import BabyLogKit

/// One compact index for activities not pinned on Today.
struct RecordCatalogSheet: View {
    enum Selection {
        case card(HomeCard)
        case kind(EventKind)
        case nursingTimer
        case breastBottle
    }

    let hiddenCards: [HomeCard]
    let onSelect: (Selection) -> Void

    @Environment(\.dismiss) private var dismiss
    @Environment(\.uiLanguage) private var language
    @Environment(\.appTheme) private var theme

    var body: some View {
        NavigationStack {
            List {
                Section(copy("喂养", "Feeding")) {
                    if hiddenCards.contains(.breast) { card(.breast, kind: .breastfeed) }
                    choose(copy("亲喂计时", "Nursing timer"), kind: .breastfeed,
                           id: "catalog-nursing-timer", action: .nursingTimer)
                    if hiddenCards.contains(.breastBottle) {
                        choose(Copy.card(.breastBottle, language), kind: .bottle,
                               id: "catalog-breast-bottle", action: .breastBottle)
                    }
                    if hiddenCards.contains(.formula) { card(.formula, kind: .bottle) }
                    if hiddenCards.contains(.pump) { event(.pump) }
                    if hiddenCards.contains(.solids) { event(.solids) }
                    if hiddenCards.contains(.water) { event(.water) }
                }
                .themedSection()
                if hiddenCards.contains(where: { [.sleep, .wet, .dirty, .diaperChange].contains($0) }) {
                    Section(copy("睡眠与尿布", "Sleep and diapers")) {
                        if hiddenCards.contains(.sleep) { card(.sleep, kind: .sleep) }
                        if hiddenCards.contains(.wet) { card(.wet, kind: .diaper) }
                        if hiddenCards.contains(.dirty) { card(.dirty, kind: .diaper) }
                        if hiddenCards.contains(.diaperChange) { card(.diaperChange, kind: .diaper) }
                    }
                    .themedSection()
                }
                if hasAny([.temperature, .growth, .supplement, .medicine, .vaccine]) {
                    Section(copy("健康与生长", "Health and growth")) {
                        if hiddenCards.contains(.temperature) { event(.temperature) }
                        if hiddenCards.contains(.growth) {
                            choose(Copy.card(.growth, language), kind: .growth,
                                   id: "add-growth", action: .kind(.growth))
                        }
                        if hiddenCards.contains(.supplement) { event(.supplement) }
                        if hiddenCards.contains(.medicine) { event(.medicine) }
                        if hiddenCards.contains(.vaccine) { event(.vaccine) }
                    }
                    .themedSection()
                }
                if hasAny([.bath, .outing, .memo, .custom]) {
                    Section(copy("日常", "Daily activities")) {
                        if hiddenCards.contains(.bath) { event(.bath) }
                        if hiddenCards.contains(.outing) { event(.outing) }
                        if hiddenCards.contains(.memo) { event(.memo) }
                        if hiddenCards.contains(.custom) { event(.custom) }
                    }
                    .themedSection()
                }
            }
            .themedList()
            .navigationTitle(copy("其他记录", "Other records"))
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .cancellationAction) {
                    Button(copy("关闭", "Close")) { dismiss() }
                        .accessibilityIdentifier("record-catalog-close")
                }
            }
        }
        .presentationDetents([.large])
    }

    private func hasAny(_ cards: [HomeCard]) -> Bool {
        cards.contains { hiddenCards.contains($0) }
    }

    private func event(_ kind: EventKind) -> some View {
        choose(UICopy.kind(kind, language), kind: kind, id: "add-\(kind.rawValue)", action: .kind(kind))
    }

    private func card(_ card: HomeCard, kind: EventKind) -> some View {
        choose(Copy.card(card, language), kind: kind, id: "catalog-\(card.rawValue)", action: .card(card))
    }

    private func choose(_ title: String, kind: EventKind, id: String, action: Selection) -> some View {
        Button {
            onSelect(action)
        } label: {
            HStack(spacing: 12) {
                KindIcon(kind: kind, size: 30)
                    .accessibilityHidden(true)
                Text(title).foregroundStyle(theme.primary)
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
        .accessibilityIdentifier(id)
    }

    private func copy(_ chinese: String, _ english: String) -> String {
        language == .zh ? chinese : english
    }
}
