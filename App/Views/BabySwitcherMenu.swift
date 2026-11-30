import SwiftUI
import CoreData
import BabyLogKit

/// Toolbar menu for switching babies. Renders nothing when there is only one baby.
struct BabySwitcherMenu: View {
    @FetchRequest(fetchRequest: Baby.lblAllByCreation()) private var babies: FetchedResults<Baby>
    @AppStorage(Prefs.selectedBabyID) private var selectedBabyID: String = ""
    @Environment(\.requestBabySwitch) private var requestBabySwitch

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
                Label(UICopy.t(.switchBaby, L10n.resolved), systemImage: "person.2.fill")
            }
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
