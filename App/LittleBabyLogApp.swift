import SwiftUI
import CoreData
import BabyLogKit

@main
struct LittleBabyLogApp: App {
    @UIApplicationDelegateAdaptor(AppDelegate.self) private var appDelegate

    init() {
        #if DEBUG
        // Schema maintenance must not initialize the normal store or its background services.
        guard !CloudKitDevelopmentSchema.isRequested else { return }
        #endif
        AppearanceMigration.apply(UserDefaults.standard)
        AIKeyStore.migrateLegacyConfigurations()
        #if DEBUG
        let arguments = ProcessInfo.processInfo.arguments
        if arguments.contains("-lbl-ui-reset") {
            Self.resetInterfaceForUITest()
        }
        if let index = arguments.firstIndex(of: "-lbl-language"), arguments.indices.contains(index + 1) {
            UserDefaults.standard.set(arguments[index + 1], forKey: AppLanguage.storageKey)
        }
        #endif
        AppServices.start()
        #if DEBUG
        DebugSampleHistory.seedIfRequested()
        #endif
    }

    var body: some Scene {
        WindowGroup {
            #if DEBUG
            if CloudKitDevelopmentSchema.isRequested {
                CloudKitDevelopmentSchemaView()
            } else {
                BabyLogWindow()
            }
            #else
            BabyLogWindow()
            #endif
        }
    }

    #if DEBUG
    /// Deletes the local store and snapshot so a later UI test starts from onboarding.
    private static func resetInterfaceForUITest() {
        if let identifier = Bundle.main.bundleIdentifier {
            UserDefaults.standard.removePersistentDomain(forName: identifier)
        }
        let files = FileManager.default
        if let directory = AppGroup.storeDirectory {
            try? files.removeItem(at: directory)
        }
        if let snapshot = AppGroup.snapshotURL {
            try? files.removeItem(at: snapshot)
        }
        let old = NSPersistentContainer.defaultDirectoryURL()
        for name in ["private.sqlite", "shared.sqlite", "widget-snapshot.json"] {
            try? files.removeItem(at: old.appendingPathComponent(name))
        }
    }
    #endif
}

private struct BabyLogWindow: View {
    @Environment(\.scenePhase) private var scenePhase
    @State private var gate = PersistenceGate()
    @AppStorage(AppLanguage.storageKey) private var languageRaw = AppLanguage.storedDefault.rawValue

    var body: some View {
        let resolvedLanguage = (AppLanguage(rawValue: languageRaw) ?? .zhHans).resolved()
        RootView()
            .environment(\.managedObjectContext, gate.controller.viewContext)
            .environment(\.persistence, gate.controller)
            .environment(gate)
            .environment(\.uiLanguage, resolvedLanguage)
            .environment(\.locale, Locale(identifier: resolvedLanguage == .zh ? "zh_Hans" : "en"))
            .id(ObjectIdentifier(gate.controller))
            .appearanceHost()
            .onChange(of: scenePhase, initial: true) { _, phase in
                // Live Activities for timers that were already running (or arrived from a partner while
                // the app wasn't in the foreground) can only be started now.
                guard phase == .active else { return }
                Task { await AppServices.sceneDidBecomeActive() }
            }
    }
}
