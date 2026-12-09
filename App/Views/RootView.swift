import SwiftUI
import CoreData
import BabyLogKit
import os

private struct RequestBabySwitchKey: EnvironmentKey {
    static let defaultValue: @MainActor (UUID) -> Void = { _ in }
}

extension EnvironmentValues {
    var requestBabySwitch: @MainActor (UUID) -> Void {
        get { self[RequestBabySwitchKey.self] }
        set { self[RequestBabySwitchKey.self] = newValue }
    }
}

struct RootView: View {
    @Environment(\.scenePhase) private var scenePhase
    @Environment(\.persistence) private var persistence
    @Environment(\.managedObjectContext) private var context
    @FetchRequest(fetchRequest: Baby.lblAllByCreation()) private var babies: FetchedResults<Baby>
    @AppStorage(Prefs.selectedBabyID) private var selectedBabyID: String = ""
    /// A `littlebabylog://` link waiting for Today to act on it. Lives here, not in a tab, because
    /// switching babies rebuilds `MainTabView`.
    @State private var pendingLink: BabySwitch.RoutedLink?
    @State private var showBlockedNavigation = false
    @State private var showMissingBaby = false
    @State private var onboardingError: String?
    @State private var shareAcceptProblem: CloudSyncProblem?
    @StateObject private var desk = AIDesk.shared
    @StateObject private var voice = VoiceSession()
    @StateObject private var activity = BabyActivity()
    @AppStorage(AppLanguage.storageKey) private var languageRaw = AppLanguage.storedDefault.rawValue

    private var language: ResolvedLanguage {
        (AppLanguage(rawValue: languageRaw) ?? .zhHans).resolved()
    }

    private var selectedBaby: Baby? {
        babies.first(where: { $0.uuid?.uuidString == selectedBabyID }) ?? babies.first
    }

    var body: some View {
        Group {
            if let error = persistence.loadError {
                ContentUnavailableView {
                    Label(UICopy.t(.couldntOpen, language), systemImage: "exclamationmark.triangle")
                } description: {
                    Text(error.localizedDescription)
                }
            } else if let baby = selectedBaby {
                // Read the route in the parent body so changes invalidate the mounted tab.
                // A closure-backed binding that reads state later can miss a cold-launch update.
                let route = pendingLink
                MainTabView(baby: baby, link: linkBinding(for: baby.uuid, snapshot: route))
                    .environment(\.requestBabySwitch, requestBabySwitch)
                    .environmentObject(desk)
                    .environmentObject(voice)
                    .environmentObject(activity)
                    .onAppear { AIDesk.current = desk }
                    .id(baby.objectID)
            } else {
                OnboardingView(onCreate: createBaby)
                    .alert(language == .zh ? "无法添加宝宝" : "Couldn't add baby",
                           isPresented: Binding(get: { onboardingError != nil }, set: { if !$0 { onboardingError = nil } })) {
                        Button(language == .zh ? "好" : "OK", role: .cancel) {}
                    } message: {
                        Text(onboardingError ?? "")
                    }
            }
        }
        .alert(Copy.missingBaby(language), isPresented: $showMissingBaby) {
            Button(language == .zh ? "知道了" : "OK", role: .cancel) {}
        }
        .alert(language == .zh ? "无法接受共享邀请" : "Couldn't accept share invitation",
               isPresented: Binding(get: { shareAcceptProblem != nil }, set: { if !$0 { shareAcceptProblem = nil } })) {
            Button(language == .zh ? "好" : "OK", role: .cancel) {}
        } message: {
            if let problem = shareAcceptProblem {
                Text(CloudSyncProblem.message(for: problem.kind, language: language))
            }
        }
        .alert(language == .zh ? "先完成当前操作" : "Finish the current action first",
               isPresented: $showBlockedNavigation) {
            Button(language == .zh ? "好" : "OK", role: .cancel) {}
        } message: {
            Text(language == .zh
                 ? "先保存或取消当前记录、语音或 AI 操作，再切换宝宝或打开新页面。"
                 : "Save or cancel the open record, recording, or AI action before switching babies or opening a new page.")
        }
        #if DEBUG
        .background(alignment: .topLeading) { AppearanceSchemeProbe() }
        #endif
        #if DEBUG && targetEnvironment(simulator)
        .overlay(alignment: .topTrailing) {
            if ProcessInfo.processInfo.arguments.contains("-lblUITestReminderTap"), let id = selectedBaby?.uuid {
                ReminderTestControl(babyID: id)
            }
        }
        #endif
        .onOpenURL { url in
            if let link = DeepLink(url: url) { DeepLinkRouter.open(link) }
        }
        // A tapped reminder notification asks for Today (see `ReminderResponder`). The link may have been parked
        // before this view existed, so also look when it appears.
        .onReceive(NotificationCenter.default.publisher(for: DeepLinkRouter.didReceiveLink)) { _ in
            deliverPendingLink()
        }
        .onReceive(NotificationCenter.default.publisher(for: ShareAcceptanceRouter.didFail)) { _ in
            deliverPendingShareFailure()
        }
        .onChange(of: scenePhase, initial: true) { _, _ in
            deliverPendingLink()
            deliverPendingShareFailure()
        }
        .onChange(of: selectedBaby?.uuid, initial: true) { _, resolved in
            let nextID = resolved?.uuidString ?? ""
            if selectedBabyID != nextID {
                selectedBabyID = nextID
            }
            deliverPendingLink()
        }
    }

    private func deliverPendingShareFailure() {
        guard scenePhase == .active, let problem = ShareAcceptanceRouter.take() else { return }
        shareAcceptProblem = problem
    }

    private func deliverPendingLink() {
        // Launch callbacks may arrive before the window is active or before @FetchRequest has its baby.
        // Leave the request parked until it can actually be routed; do not consume it during onboarding.
        guard scenePhase == .active, selectedBaby != nil,
              let link = DeepLinkRouter.take() else { return }
        open(link)
    }

    private func createBaby(name: String, birthDate: Date) -> Bool {
        do {
            let id = try context.performIsolatedWrite { writer in
                Baby.create(name: name, birthDate: birthDate, in: writer).uuid
            }
            if let id { selectedBabyID = id.uuidString }
            Haptics.success()
            return true
        } catch {
            onboardingError = error.localizedDescription
            return false
        }
    }

    private func requestBabySwitch(_ id: UUID) {
        guard selectedBaby?.uuid != id, babies.contains(where: { $0.uuid == id }),
              allowsNavigation(to: id, replacesScreen: false) else { return }
        pendingLink = nil
        selectedBabyID = id.uuidString
    }

    private func allowsNavigation(to id: UUID, replacesScreen: Bool) -> Bool {
        let allowed = BabySwitch.allowsNavigation(current: selectedBaby?.uuid, target: id,
                                                  replacesScreen: replacesScreen,
                                                  voicePresented: voice.isPresented, work: activity.work())
        if !allowed { showBlockedNavigation = true }
        return allowed
    }

    private func linkBinding(for baby: UUID?, snapshot: BabySwitch.RoutedLink?) -> Binding<DeepLink?> {
        Binding(
            get: { snapshot?.link(for: baby) },
            set: { newLink in
                // An outgoing view cannot consume a newer request or another baby's link.
                if newLink == nil, snapshot?.link(for: baby) != nil, pendingLink == snapshot {
                    pendingLink = nil
                }
            }
        )
    }

    private func open(_ link: DeepLink) {
        let known = Set(babies.compactMap(\.uuid))
        guard !known.isEmpty else { return }
        guard StartRouting.knownBaby(link, knownBabyIDs: known) else {
            showMissingBaby = true
            return
        }
        guard let id = link.babyID ?? selectedBaby?.uuid else { return }
        let replacesScreen: Bool
        if case .today = link { replacesScreen = false } else { replacesScreen = true }
        guard allowsNavigation(to: id, replacesScreen: replacesScreen) else { return }

        showMissingBaby = false
        pendingLink = BabySwitch.RoutedLink(link: link, owner: id)
        #if DEBUG && targetEnvironment(simulator)
        if case .timeline = link {
            Logger(subsystem: "app.littlebabylog", category: "reminders").notice("Foreground reminder routed into the selected tab")
        }
        #endif
        if id != selectedBaby?.uuid { selectedBabyID = id.uuidString }
    }
}

#if DEBUG
/// Reports the resolved color scheme so a test can wait for a real appearance change.
private struct AppearanceSchemeProbe: View {
    @Environment(\.colorScheme) private var scheme

    var body: some View {
        Color.clear
            .frame(width: 4, height: 4)
            .accessibilityElement()
            .accessibilityIdentifier("appearance-scheme")
            .accessibilityLabel(scheme == .dark ? "dark" : "light")
            .allowsHitTesting(false)
    }
}
#endif

#Preview {
    RootView()
        .previewEnvironment()
}


#if DEBUG && targetEnvironment(simulator)
private struct ReminderTestControl: View {
    let babyID: UUID
    @State private var status: Bool?
    @State private var scheduling = false

    var body: some View {
        if let status {
            Text(status ? "Scheduled" : "Could not schedule")
                .accessibilityIdentifier(status ? "test-reminder-scheduled" : "test-reminder-schedule-failed")
        } else {
            Button("Schedule test reminder") {
                scheduling = true
                Task { status = await DebugHooks.scheduleUITestReminder(babyID: babyID) }
            }
            .buttonStyle(.borderedProminent)
            .disabled(scheduling)
            .accessibilityIdentifier("test-reminder-arm")
        }
    }
}
#endif
