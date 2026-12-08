import SwiftUI
import CoreData
import BabyLogKit

/// Toolbar menu for switching babies. Renders nothing when there is only one baby.
struct BabySwitcherMenu: View {
    @FetchRequest(fetchRequest: Baby.lblAllByCreation()) private var babies: FetchedResults<Baby>
    @AppStorage(Prefs.selectedBabyID) private var selectedBabyID: String = ""
    @Environment(\.requestBabySwitch) private var requestBabySwitch
    @Environment(\.uiLanguage) private var language
    @Environment(\.appTheme) private var theme

    private var selected: Baby? {
        babies.first(where: { $0.uuid?.uuidString == selectedBabyID }) ?? babies.first
    }

    var body: some View {
        if babies.count > 1 {
            Menu {
                ForEach(babies, id: \.objectID) { baby in
                    Button {
                        if let id = baby.uuid { requestBabySwitch(id) }
                    } label: {
                        if baby.objectID == selected?.objectID {
                            Label(baby.displayName, systemImage: "checkmark")
                        } else {
                            Text(baby.displayName)
                        }
                    }
                }
            } label: {
                Image(systemName: "person.2.fill")
                    .font(.system(size: 18, weight: .medium))
                    .foregroundStyle(theme.accent)
                    .frame(width: 44, height: 44)
                    .background(theme.surface, in: Circle())
                    .contentShape(Rectangle())
            }
            .accessibilityLabel(UICopy.t(.switchBaby, language))
        }
    }
}

#Preview {
    NavigationStack {
        Text("Hello")
            .toolbar { BabySwitcherMenu() }
    }
    .previewEnvironment()
}
