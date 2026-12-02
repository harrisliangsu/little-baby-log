import SwiftUI
import CoreData
import BabyLogKit

/// Which functions sit in the log area. Cards in that list are the large shortcuts.
/// Functions left out remain available from the other-records sheet. Pinning never changes history.
struct HomeCardsSettingsView: View {
    @FetchRequest(fetchRequest: Baby.lblAllByCreation()) private var babies: FetchedResults<Baby>
    @AppStorage(Prefs.selectedBabyID) private var selectedBabyID = ""
    @AppStorage(AppLanguage.storageKey) private var languageRaw = AppLanguage.storedDefault.rawValue
    @AppStorage(HomeLayoutStore.storageKey) private var layoutJSON = ""

    private var language: ResolvedLanguage {
        (AppLanguage(rawValue: languageRaw) ?? .zhHans).resolved()
    }

    private var baby: Baby? {
        babies.first { $0.uuid?.uuidString == selectedBabyID } ?? babies.first
    }

    var body: some View {
        Form {
            if let baby, let id = baby.uuid {
                editor(id: id)
            }
        }
        .themedList()
        .navigationTitle(Copy.homeCards(language))
        .navigationBarTitleDisplayMode(.inline)
    }

    @ViewBuilder
    private func editor(id: UUID) -> some View {
        let layout = HomeLayoutStore.load(babyID: id, from: layoutData)
        Section {
            Picker(Copy.feedStyle(language), selection: preference(id, layout)) {
                ForEach(FeedPreference.allCases) { item in
                    Text(Copy.preference(item, language)).tag(item)
                }
            }
            Button(language == .zh ? "应用推荐卡片" : "Apply recommended cards") {
                write(layout.applyingSuggestedCards(), id)
            }
            .disabled(layout.recordCards == layout.preference.suggestedCards)
            .accessibilityIdentifier("home-cards-recommended")
        }
        .themedSection()

        Section {
            Toggle(language == .zh ? "详细" : "Detail", isOn: details(id, layout))
                .accessibilityIdentifier("record-details")
            ForEach(HomeCard.defaultOrder) { card in
                cardToggle(card, id: id, layout: layout)
            }
        } header: {
            Text(language == .zh ? "常用记录" : "Common records")
        } footer: {
            Text(language == .zh ? "开启后显示在首页。" : "Turn on a card to show it on Today.")
        }
        .themedSection()

        Section {
            ForEach(HomeCard.allCases.filter { !$0.isCore }) { card in
                cardToggle(card, id: id, layout: layout)
            }
        } header: {
            Text(language == .zh ? "其他记录" : "Other records")
        }
        .themedSection()

        Section {
            ForEach(layout.recordCards) { card in
                HStack {
                    Text(Copy.card(card, language))
                    Spacer()
                    Button {
                        reorder(card, up: true, layout: layout, id: id)
                    } label: {
                        Image(systemName: "chevron.up").frame(minWidth: 44, minHeight: 44)
                    }
                    .buttonStyle(.borderless)
                    .disabled(layout.recordCards.first == card)
                    .accessibilityLabel(language == .zh ? "上移\(Copy.card(card, language))" : "Move \(Copy.card(card, language)) up")
                    Button {
                        reorder(card, up: false, layout: layout, id: id)
                    } label: {
                        Image(systemName: "chevron.down").frame(minWidth: 44, minHeight: 44)
                    }
                    .buttonStyle(.borderless)
                    .disabled(layout.recordCards.last == card)
                    .accessibilityLabel(language == .zh ? "下移\(Copy.card(card, language))" : "Move \(Copy.card(card, language)) down")
                }
            }
        } header: {
            Text(language == .zh ? "首页顺序" : "Home order")
        }
        .themedSection()
    }

    private func cardToggle(_ card: HomeCard, id: UUID, layout: BabyHomeLayout) -> some View {
        Toggle(isOn: visible(id, layout, card)) {
            Label {
                Text(Copy.card(card, language))
            } icon: {
                KindIcon(kind: card.eventKind, size: 24)
                    .accessibilityHidden(true)
            }
        }
        .accessibilityIdentifier("home-card-\(card.rawValue)")
    }

    private func reorder(_ card: HomeCard, up: Bool, layout: BabyHomeLayout, id: UUID) {
        write(layout.moving(card, up: up), id)
    }

    private var layoutData: Data? {
        layoutJSON.isEmpty ? nil : Data(layoutJSON.utf8)
    }

    private func preference(_ id: UUID, _ layout: BabyHomeLayout) -> Binding<FeedPreference> {
        Binding(
            get: { layout.preference },
            set: { write(layout.settingPreference($0), id) }
        )
    }

    private func details(_ id: UUID, _ layout: BabyHomeLayout) -> Binding<Bool> {
        Binding(
            get: { layout.showsDetail },
            set: { write(layout.settingDetails($0), id) }
        )
    }

    private func visible(_ id: UUID, _ layout: BabyHomeLayout, _ card: HomeCard) -> Binding<Bool> {
        Binding(
            get: { layout.cards.contains(card) },
            set: { write(layout.setting(card, visible: $0), id) }
        )
    }

    private func write(_ layout: BabyHomeLayout, _ id: UUID) {
        let data = HomeLayoutStore.save(layout, babyID: id, into: layoutData)
        layoutJSON = String(data: data, encoding: .utf8) ?? layoutJSON
    }
}
