import SwiftUI
import UIKit
import Combine
import CoreData
import BabyLogKit

struct TodayView: View {
    @ObservedObject var baby: Baby
    let day: Date
    @Binding var link: DeepLink?
    private let isTabActive: Bool

    @Environment(\.scenePhase) private var scenePhase
    @Environment(\.managedObjectContext) private var context
    @Environment(\.persistence) private var persistence
    @Environment(\.appTheme) private var theme
    @AppStorage(AppLanguage.storageKey) private var languageRaw = AppLanguage.storedDefault.rawValue
    @AppStorage(HomeLayoutStore.storageKey) private var layoutJSON = ""

    private var language: ResolvedLanguage {
        (AppLanguage(rawValue: languageRaw) ?? .zhHans).resolved()
    }
    @FetchRequest private var running: FetchedResults<LogEvent>
    @FetchRequest private var allEvents: FetchedResults<LogEvent>

    @State private var editor: EditorTarget?
    @State private var nursing: NursingSheetItem?
    @State private var feedChoice = false
    @State private var chosenFeedCard: HomeCard?
    @State private var feedback = 0
    @Binding var timelineCard: HomeCard?
    @State private var isVisible = false
    @State private var showingCatalog = false
    @State private var catalogSelection: RecordCatalogSheet.Selection?
    @AppStorage(AIPreferences.enabledKey) private var aiEnabled = false
    @State private var showAIDraft = false
    @State private var showHomeCards = false
    @State private var reorderOwner = UUID()
    @ObservedObject private var reorder = WindowReorder.shared
    @State private var reminderCard: HomeCard?
    @State private var upNextInfo: UpNextView.Forecast?
    @State private var timerWriteError: String?
    /// Relative labels refresh on a timer. The list itself is not a TimelineView:
    /// wrapping it rebuilt the whole scroll view, and the bottom section only appeared
    /// once that rebuild was already under way.
    @State private var now = Date()
    /// Bumps when the store saves, so the cards re-read the context the form just wrote.
    @State private var savedRecords = 0
    /// Re-read after writing: FetchedResults under a sheet may still show the previous snapshot.
    @State private var displayedEvents: [LogEvent]?

    init(baby: Baby, day: Date, link: Binding<DeepLink?> = .constant(nil), timelineCard: Binding<HomeCard?> = .constant(nil), isTabActive: Bool = true) {
        _baby = ObservedObject(wrappedValue: baby)
        self.day = day
        self.isTabActive = isTabActive
        _timelineCard = timelineCard
        _link = link
        _running = FetchRequest(fetchRequest: LogEvent.requestRunning(baby: baby))
        _allEvents = FetchRequest(fetchRequest: LogEvent.requestAll(baby: baby))
    }

    private var layout: BabyHomeLayout {
        guard let id = baby.uuid else { return BabyHomeLayout() }
        let data = layoutJSON.isEmpty ? nil : Data(layoutJSON.utf8)
        return HomeLayoutStore.load(babyID: id, from: data)
    }

    private var canEditBaby: Bool {
        persistence.canEdit(baby)
    }

    private var runningNursing: LogEvent? {
        running.first(where: { $0.kind == .breastfeed })
    }

    private var allowsReorder: Bool {
        isTabActive && editor == nil && nursing == nil && !feedChoice
            && timelineCard == nil && !showingCatalog && !showAIDraft && !showHomeCards
            && reminderCard == nil && upNextInfo == nil
    }

    var body: some View {
        let events = displayedEvents ?? Array(allEvents)
        let care = CareRollup.make(events: events, now: now)
        let recordCards = layout.recordCards
        let projection = reorder.projection(for: reorderOwner)
        List {
                babyHeader
                    .listRowInsets(EdgeInsets(top: 8, leading: 20, bottom: 8, trailing: 16))
                    .listRowSeparator(.hidden)
                    .listRowBackground(Color.clear)

                if !running.isEmpty {
                    Section {
                        ForEach(running, id: \.objectID) { event in
                            ActiveTimerRow(
                                event: event,
                                onWake: { wake(event) },
                                onOpen: { openNursing(event) }
                            )
                        }
                    }
                    .themedSection()
                }

                Section {
                    ForEach(projection?.order ?? recordCards) { card in
                        ReorderableRecordCard(
                            card: card,
                            detailed: layout.isDetailed(card),
                            care: care,
                            activityEvents: card.isCore ? [] : events,
                            now: now,
                            savedRecords: savedRecords,
                            owner: reorderOwner,
                            lifted: projection?.source == card && projection?.hasLiftedPreview == true,
                            siblings: recordCards,
                            onOpen: { timelineCard = card },
                            onAdd: { add(card) },
                            move: { source, target in
                                saveLayout(layout.moving(source, onto: target))
                            }
                        )
                        .swipeActions(edge: .trailing, allowsFullSwipe: false) {
                            Button {
                                reminderCard = card
                            } label: {
                                Label(language == .zh ? "设提醒" : "Remind", systemImage: "bell")
                            }
                            .tint(.indigo)
                            .accessibilityIdentifier("card-swipe-reminder")
                        }
                        .accessibilityAction(named: Text(language == .zh ? "设提醒" : "Set reminder")) {
                            reminderCard = card
                        }
                        .accessibilityActions {
                            if recordCards.first != card {
                                Button(language == .zh ? "上移" : "Move up") {
                                    saveLayout(layout.moving(card, up: true))
                                }
                            }
                            if recordCards.last != card {
                                Button(language == .zh ? "下移" : "Move down") {
                                    saveLayout(layout.moving(card, up: false))
                                }
                            }
                        }
                    }
                } header: {
                    VStack(alignment: .leading, spacing: 0) {
                    HStack(spacing: 8) {
                        Text(UICopy.t(.newPrefix, language))
                        Spacer(minLength: 8)
                        Button {
                            showingCatalog = true
                        } label: {
                            Image(systemName: "square.grid.2x2.fill")
                                .font(.body.weight(.semibold))
                                .frame(width: 44, height: 44)
                                .contentShape(Rectangle())
                        }
                        .buttonStyle(.borderless)
                        .disabled(!canEditBaby)
                        .accessibilityIdentifier("open-record-catalog")
                        .accessibilityLabel(UICopy.t(.otherLog, language))
                        Button {
                            showHomeCards = true
                        } label: {
                            Image(systemName: "slider.horizontal.3")
                                .font(.body.weight(.semibold))
                                .frame(width: 44, height: 44)
                                .contentShape(Rectangle())
                        }
                        .buttonStyle(.borderless)
                        .accessibilityIdentifier("home-cards-config")
                        .accessibilityLabel(language == .zh ? "配置记录" : "Choose records")
                    }
                    .textCase(nil)
                    #if DEBUG
                    Text(layout.recordCards.map(\.rawValue).joined(separator: ","))
                        .frame(width: 1, height: 1)
                        .opacity(0.01)
                        .clipped()
                        .accessibilityIdentifier("home-card-order")
                    #endif
                    }
                }
                .themedSection()

                UpNextView(baby: baby, now: now, onShowInfo: { upNextInfo = $0 })
            }
            .themedList()
            .onChange(of: day) { _, _ in savedRecords += 1 }
            .task(id: isTabActive) {
                guard isTabActive else { return }
                now = Date()
                while !Task.isCancelled {
                    try? await Task.sleep(for: .seconds(30))
                    guard !Task.isCancelled else { break }
                    now = Date()
                }
            }
        .navigationTitle(baby.displayName)
        #if DEBUG
        .background(alignment: .topLeading) {
            SaveTraceProbe(babyID: SaveTrace.babyID(baby.uuid), contextID: SaveTrace.contextID(context))
        }
        #endif
        .navigationBarTitleDisplayMode(.inline)
        .toolbar(.hidden, for: .navigationBar)
        .sheet(item: $upNextInfo) { forecast in
            UpNextInfoSheet(name: baby.displayName, forecast: forecast)
                .adoptedAppearance()
        }
        .sheet(isPresented: $showAIDraft) {
            AIChatView(baby: baby)
                .adoptedAppearance()
        }
        .sheet(isPresented: $showingCatalog, onDismiss: openCatalogSelection) {
            RecordCatalogSheet(hiddenCards: layout.otherCards) { selection in
                catalogSelection = selection
                showingCatalog = false
            }
            .adoptedAppearance()
        }
        .sheet(item: $reminderCard) { card in
            RecordReminderSheet(recordName: Copy.card(card, language), language: language, babyID: baby.uuid, card: card)
                .adoptedAppearance()
        }
        .sheet(isPresented: $showHomeCards) {
            NavigationStack {
                HomeCardsSettingsView()
                    .toolbar {
                        ToolbarItem(placement: .confirmationAction) {
                            Button(language == .zh ? "完成" : "Done") { showHomeCards = false }
                                .accessibilityIdentifier("home-cards-done")
                        }
                    }
            }
            .adoptedAppearance()
        }
        .onAppear {
            isVisible = true
            WindowReorder.shared.setActive(allowsReorder, owner: reorderOwner)
        }
        .onChange(of: allowsReorder) { _, active in
            WindowReorder.shared.setActive(active, owner: reorderOwner)
        }
        .onChange(of: layoutJSON) { _, _ in WindowReorder.shared.cancel(owner: reorderOwner) }
        .onChange(of: baby.objectID) { _, _ in WindowReorder.shared.cancel(owner: reorderOwner) }
        .onDisappear {
            isVisible = false
            WindowReorder.shared.setActive(false, owner: reorderOwner)
        }
        .sensoryFeedback(.success, trigger: feedback)
        .alert(language == .zh ? "无法更新计时" : "Couldn't update the timer",
               isPresented: Binding(get: { timerWriteError != nil }, set: { if !$0 { timerWriteError = nil } })) {
            Button(language == .zh ? "好" : "OK", role: .cancel) {}
        } message: {
            Text(timerWriteError ?? "")
        }
        .task(id: deliverableLink?.url) {
            // MainTabView retains its hidden tabs. An off-screen Today (or yesterday’s Today
            // during a midnight resume) must not clear this before its active instance can present.
            guard !Task.isCancelled, let destination = deliverableLink else { return }
            link = nil
            open(destination)
        }
        .onReceive(NotificationCenter.default.publisher(for: .NSManagedObjectContextDidSave, object: context)) { _ in
            savedRecords += 1
        }
        .onReceive(NotificationCenter.default.publisher(for: NSManagedObjectContext.didMergeChangesObjectIDsNotification, object: context)) { _ in
            // History, widgets and the other editors save through a separate writer.
            savedRecords += 1
        }
        .onChange(of: isTabActive) { _, active in
            if active { savedRecords += 1 }
        }
        .onChange(of: savedRecords) { _, _ in
            let rows = (try? context.fetch(LogEvent.requestAll(baby: baby))) ?? Array(allEvents)
            // A foreground sheet may suspend the list's publisher. Re-anchor to the
            // save time before filtering out records that are actually in the future.
            let savedAt = Date.now
            now = savedAt
            displayedEvents = rows
            let fresh = CareRollup.make(events: rows, now: savedAt)
            let formula = fresh.lastFormulaML.map { String(Int($0)) } ?? "nil"
            let breast = fresh.lastBreastSeconds.map { String(Int($0)) } ?? "nil"
            SaveTrace.shared.record("todayFetch rows=\(rows.count) formula=\(formula) breast=\(breast)")
        }
        .sheet(item: $editor, onDismiss: { savedRecords += 1 }) { target in
            EventEditorView(baby: baby, target: target)
                .interactiveDismissDisabled(true)
                .adoptedAppearance()
        }
        .sheet(isPresented: $feedChoice, onDismiss: {
            if let card = chosenFeedCard {
                chosenFeedCard = nil
                editor = .card(card)
            }
        }) {
            FeedingMethodSheet(babyName: baby.displayName) { card in
                chosenFeedCard = card
                feedChoice = false
            }
            .adoptedAppearance()
        }
        .sheet(item: $nursing) { item in
            BreastTimerView(event: item.event, suggestedSide: item.suggestedSide)
                .adoptedAppearance()
        }

    }

    private var babyHeader: some View {
        HStack(spacing: 12) {
            SavedBabyAvatar(id: baby.uuid, size: 60)
                .accessibilityHidden(true)
            VStack(alignment: .leading, spacing: 3) {
                Text(baby.displayName)
                    .font(.title2.weight(.semibold))
                    .foregroundStyle(theme.primaryText)
                    .lineLimit(2)
                if let birthday = baby.birthDate {
                    Text(BabyProfileAge.description(birthDate: birthday, language: language))
                        .font(.footnote)
                        .foregroundStyle(theme.secondary)
                }
            }
            .accessibilityElement(children: .combine)
            .accessibilityAddTraits(.isHeader)
            .accessibilityIdentifier("today-baby-title")
            .layoutPriority(1)
            Spacer(minLength: 0)
            BabySwitcherMenu()
                .buttonStyle(.borderless)
            if aiEnabled, AIRuntime.access().maySend {
                Button {
                    guard AIRuntime.access().maySend else { return }
                    showAIDraft = true
                } label: {
                    Image(systemName: "bubble.left.fill")
                        .font(.system(size: 19, weight: .medium))
                        .overlay(alignment: .topTrailing) {
                            Image(systemName: "sparkle")
                                .font(.system(size: 10, weight: .semibold))
                                .offset(x: 4, y: -4)
                        }
                        .foregroundStyle(theme.accent)
                        .frame(width: 44, height: 44)
                        .background(theme.surface, in: Circle())
                        .contentShape(Rectangle())
                }
                .buttonStyle(.borderless)
                .accessibilityLabel(language == .zh ? "AI 对话" : "AI chat")
                .accessibilityIdentifier("ai-record-draft")
            }
        }
        .frame(minHeight: 64)
    }

    // MARK: Actions

    private var deliverableLink: DeepLink? {
        guard isVisible, isTabActive, timelineCard == nil, scenePhase == .active, Calendar.current.isDateInToday(day),
              editor == nil, nursing == nil, !feedChoice, !showingCatalog,
              !showAIDraft, !showHomeCards, reminderCard == nil, upNextInfo == nil else { return nil }
        // The navigation stack consumes timeline links; the two views must not race.
        if let link, case .timeline = link { return nil }
        return link
    }

    /// Called only on an active Today, with no other local sheet competing for presentation.
    private func open(_ link: DeepLink) {
        switch link {
        case .today:
            timelineCard = nil
        case .start:
            guard let composer = StartRouting.composer(for: link) else { return }
            switch composer {
            case .feedingChoice: feedChoice = true
            case .editor(let card): editor = .card(card)
            }
        case .timeline:
            break // Owned by MainTabView's navigation stack.
        case .nursing, .log(.breastfeed, _):
            startNursing()
        case .log(let kind, _):
            editor = .new(kind)
        }
    }

    private func saveLayout(_ next: BabyHomeLayout) {
        guard let id = baby.uuid else { return }
        let data = HomeLayoutStore.save(next, babyID: id, into: layoutJSON.isEmpty ? nil : Data(layoutJSON.utf8))
        layoutJSON = String(decoding: data, as: UTF8.self)
    }

    private func openCatalogSelection() {
        guard let selection = catalogSelection else { return }
        catalogSelection = nil
        switch selection {
        case .card(let card): add(card)
        case .kind(let kind): editor = .new(kind)
        case .nursingTimer: startNursing()
        case .breastBottle: editor = .breastBottle
        }
    }

    private func add(_ card: HomeCard) {
        guard canEditBaby else { return }
        editor = .card(card)
    }

    private func wake(_ event: LogEvent) {
        guard canEditBaby else { return }
        if event.kind == .bath || event.kind == .outing {
            finishActivity(event)
            return
        }
        guard let babyID = baby.uuid, let eventID = event.uuid else { return }
        do {
            let completed = try context.performIsolatedWrite { writer in
                WidgetActions.finishSleep(babyID: babyID, expectedEventID: eventID, in: writer)
            }
            if completed {
                savedRecords += 1
                feedback += 1
            }
        } catch {
            timerWriteError = error.localizedDescription
        }
    }

    private func finishActivity(_ event: LogEvent) {
        guard canEditBaby else { return }
        let eventID = event.objectID
        let ownerID = baby.objectID
        do {
            let stopped = try context.performIsolatedWrite { writer in
                let active = try writer.savedRecord(eventID, as: LogEvent.self)
                guard active.baby?.objectID == ownerID, active.isRunning,
                      active.kind == .bath || active.kind == .outing,
                      let start = active.startDate else { return false }
                active.endDate = max(Date.now, start)
                active.modifiedAt = Date.now
                return true
            }
            if stopped {
                savedRecords += 1
                feedback += 1
            }
        } catch {
            timerWriteError = error.localizedDescription
        }
    }

    private func nextSide() -> BreastSide? {
        let request = LogEvent.requestLatest(baby: baby, kinds: [.breastfeed], finishedOnly: true)
        let latest = (try? context.fetch(request))?.first
        return latest?.lastSide?.other
    }

    private func startNursing() {
        guard canEditBaby else { return }
        if let existing = runningNursing {
            openNursing(existing)
            return
        }
        let suggestion = nextSide()
        let babyID = baby.objectID
        do {
            let eventID = try context.performIsolatedWrite { writer in
                let target = try writer.savedRecord(babyID, as: Baby.self)
                if let existing = try writer.fetch(LogEvent.requestRunning(baby: target)).first(where: { $0.kind == .breastfeed }) {
                    return existing.objectID
                }
                let event = LogEvent.create(kind: .breastfeed, for: target, in: writer)
                try writer.obtainPermanentIDs(for: [event])
                return event.objectID
            }
            let event = try context.savedRecord(eventID, as: LogEvent.self)
            savedRecords += 1
            nursing = NursingSheetItem(event: event, suggestedSide: suggestion)
        } catch {
            timerWriteError = error.localizedDescription
        }
    }

    private func openNursing(_ event: LogEvent) {
        nursing = NursingSheetItem(event: event, suggestedSide: nextSide())
    }

}

private struct ReorderableRecordCard: View {
    private let reorder = WindowReorder.shared
    let card: HomeCard
    let detailed: Bool
    let care: CareRollup
    let activityEvents: [LogEvent]
    let now: Date
    let savedRecords: Int
    let owner: UUID
    let lifted: Bool
    let siblings: [HomeCard]
    let onOpen: () -> Void
    let onAdd: () -> Void
    let move: (HomeCard, HomeCard) -> Void

    var body: some View {
        CareCardRow(
            card: card,
            detailed: detailed,
            care: care,
            now: now,
            activityEvents: activityEvents,
            onOpen: {
                guard !reorder.blocksActivation(of: card) else { return }
                onOpen()
            },
            onAdd: {
                guard !reorder.blocksActivation(of: card) else { return }
                onAdd()
            }
        )
        // This is the placeholder in the draft slot. A window snapshot follows the touch.
        .opacity(lifted ? 0.20 : 1)
        .id("\(card.id)-\(savedRecords)")
        .background {
            CardReorderInstaller(card: card, owner: owner, siblings: siblings, move: move)
        }
        .listRowInsets(EdgeInsets(top: 3, leading: 14, bottom: 3, trailing: 14))
        .listRowSeparator(.hidden)
        .listRowBackground(Color.clear)
    }
}

/// Sees the long-press drag from the window, because a row-level drag never receives the XCTest touch.
private final class WindowReorder: NSObject, ObservableObject, UIGestureRecognizerDelegate {
    static let shared = WindowReorder()
    struct Projection {
        let owner: UUID
        let source: HomeCard
        let order: [HomeCard]
        let hasLiftedPreview: Bool
    }

    @Published private var projection: Projection?
    private var draft: HomeCardDrag?
    private var dropMove: ((HomeCard, HomeCard) -> Void)?
    private var preview: LiftedRecordPreview?

    func projection(for owner: UUID) -> Projection? {
        projection?.owner == owner ? projection : nil
    }

    private override init() {
        super.init()
        NotificationCenter.default.addObserver(
            self, selector: #selector(applicationWillResignActive(_:)),
            name: UIApplication.willResignActiveNotification, object: nil
        )
    }

    @objc private func applicationWillResignActive(_ note: Notification) {
        clearDrag()
    }
    private struct RowKey: Hashable {
        let owner: UUID
        let card: HomeCard
    }

    private final class RowReference {
        weak var view: ReorderInstallView?
        init(_ view: ReorderInstallView) { self.view = view }
    }

    private var rows: [RowKey: RowReference] = [:]

    func register(_ row: ReorderInstallView) {
        guard let owner = row.owner else { return }
        let key = RowKey(owner: owner, card: row.card)
        if row.window != nil {
            rows[key] = RowReference(row)
        } else if rows[key]?.view === row {
            rows[key] = nil
        }
    }


    private var installed: Set<ObjectIdentifier> = []
    private var activeOwner: UUID?
    private var source: HomeCard?
    private var lastHeldCard: HomeCard?
    private var releasedAt: TimeInterval = -.infinity

    // SwiftUI may dispatch a button action as the UIKit recognizer finishes the same
    // touch. A recognized hold is never a tap, including when the row did not move.
    func blocksActivation(of card: HomeCard) -> Bool {
        source == card ||
            (lastHeldCard == card && ProcessInfo.processInfo.systemUptime - releasedAt < 0.22)
    }

    private func recordRelease() {
        if let source {
            lastHeldCard = source
            releasedAt = ProcessInfo.processInfo.systemUptime
        }
    }

    private var start = CGPoint.zero
    private var last = CGPoint.zero
    private var scroll: UIScrollView?
    private var scrollWasEnabled = true

    func setActive(_ active: Bool, owner: UUID) {
        if active {
            if activeOwner != owner { clearDrag() }
            activeOwner = owner
        } else if activeOwner == owner {
            activeOwner = nil
            clearDrag()
        }
    }

    func cancel(owner: UUID) {
        if activeOwner == owner { clearDrag() }
    }

    func install(on window: UIWindow) {
        let key = ObjectIdentifier(window)
        guard installed.insert(key).inserted else { return }
        let press = UILongPressGestureRecognizer(target: self, action: #selector(handle(_:)))
        press.minimumPressDuration = 0.45
        // Leave scrolling and horizontal swipe actions alone before a press is recognized.
        press.allowableMovement = 18
        press.cancelsTouchesInView = true
        press.delegate = self
        window.addGestureRecognizer(press)
    }

    func gestureRecognizer(
        _ gestureRecognizer: UIGestureRecognizer,
        shouldRecognizeSimultaneouslyWith otherGestureRecognizer: UIGestureRecognizer
    ) -> Bool {
        true
    }

    /// Other buttons must not see this recognizer. A window-wide press made XCTest wait out the job.
    func gestureRecognizer(_ gestureRecognizer: UIGestureRecognizer, shouldReceive touch: UITouch) -> Bool {
        guard activeOwner != nil, let window = gestureRecognizer.view as? UIWindow else { return false }
        return card(at: touch.location(in: window), in: window) != nil
    }

    @objc private func handle(_ gesture: UILongPressGestureRecognizer) {
        guard activeOwner != nil, let window = gesture.view as? UIWindow else {
            clearDrag()
            return
        }
        let point = gesture.location(in: window)
        if point != .zero { last = point }
        switch gesture.state {
        case .began:
            begin(at: point, in: window)
        case .changed:
            preview?.follow(last)
            updateDraft(at: last, animated: true)
        case .ended:
            updateDraft(at: point == .zero ? last : point, animated: false)
            let finalMove = draft.flatMap { drag in drag.destination.map { (drag.source, $0) } }
            let save = dropMove
            if let (from, to) = finalMove { save?(from, to) }
            clearDrag()
        case .cancelled, .failed:
            clearDrag()
        default:
            break
        }
    }

    private func begin(at point: CGPoint, in window: UIWindow) {
        guard let owner = activeOwner, let card = card(at: point, in: window),
              let row = rows[RowKey(owner: owner, card: card)]?.view,
              let frame = row.visibleFrame(in: window) else { return }

        let order = row.siblings
        let midpoints = order.reduce(into: [HomeCard: CGFloat]()) { result, sibling in
            if let slot = rows[RowKey(owner: owner, card: sibling)]?.view?.visibleFrame(in: window) {
                result[sibling] = slot.midY
            }
        }
        guard let drag = HomeCardDrag(source: card, order: order, midpoints: midpoints, startingY: point.y) else {
            return
        }

        start = point
        last = point
        source = card
        draft = drag
        dropMove = row.move
        holdScroll(at: start, in: window)

        // Snapshot before fading/repositioning the real row.
        if let lifted = LiftedRecordPreview(frame: frame, start: start, in: window) {
            preview = lifted
            window.addSubview(lifted)
            lifted.raise()
        }
        publish(drag, owner: owner, animated: false)
    }

    private func updateDraft(at point: CGPoint, animated: Bool) {
        guard var drag = draft, let owner = activeOwner, drag.update(to: point.y) else { return }
        draft = drag
        // End-state geometry can arrive on .ended only. Persist it without a
        // last-moment intermediate layout; any held touch previews on .changed.
        if animated { publish(drag, owner: owner, animated: true) }
    }

    private func publish(_ drag: HomeCardDrag, owner: UUID, animated: Bool) {
        let projected = Projection(owner: owner, source: drag.source, order: drag.order, hasLiftedPreview: preview != nil)
        if animated && !UIAccessibility.isReduceMotionEnabled {
            withAnimation(.easeInOut(duration: 0.20)) { projection = projected }
        } else {
            projection = projected
        }
    }

    private func clearDrag() {
        recordRelease()
        source = nil
        draft = nil
        dropMove = nil
        preview?.layer.removeAllAnimations()
        preview?.removeFromSuperview()
        preview = nil
        if projection != nil { projection = nil }
        releaseScroll()
    }

    private func holdScroll(at point: CGPoint, in window: UIWindow?) {
        guard let window, scroll == nil else { return }
        var view = window.hitTest(point, with: nil)
        while let current = view {
            if let scroller = current as? UIScrollView {
                scrollWasEnabled = scroller.isScrollEnabled
                scroller.isScrollEnabled = false
                scroll = scroller
                return
            }
            view = current.superview
        }
    }

    private func releaseScroll() {
        scroll?.isScrollEnabled = scrollWasEnabled
        scroll = nil
    }

    /// The card under the finger: our row frame first, then a summary button in the window.
    private func card(at point: CGPoint, in window: UIWindow?) -> HomeCard? {
        guard let window, let owner = activeOwner else { return nil }
        // List scrolling can move a row without relaying a layout change to its representable.
        let hits = rows.compactMap { entry -> (card: HomeCard, area: CGFloat)? in
            guard entry.key.owner == owner,
                  let frame = entry.value.view?.visibleFrame(in: window), frame.contains(point) else { return nil }
            return (entry.key.card, frame.width * frame.height)
        }
        if let nearest = hits.min(by: { $0.area < $1.area }) { return nearest.card }
        var view = window.hitTest(point, with: nil)
        while let current = view {
            switch current.accessibilityIdentifier {
            case "summary-breast": return .breast
            case "summary-formula": return .formula
            case "summary-wet": return .wet
            case "summary-dirty": return .dirty
            case "summary-change": return .diaperChange
            case "summary-sleep": return .sleep
            default: break
            }
            view = current.superview
        }
        return nil
    }
}

/// The real row's snapshot travels above the list without stealing the original touch.
private final class LiftedRecordPreview: UIView {
    private let startingCenter: CGPoint
    private let startingTouch: CGPoint

    init?(frame: CGRect, start: CGPoint, in window: UIWindow) {
        let content: UIView
        if let snapshot = window.resizableSnapshotView(from: frame, afterScreenUpdates: false, withCapInsets: .zero) {
            content = snapshot
        } else {
            let renderer = UIGraphicsImageRenderer(size: frame.size)
            var drawn = false
            let image = renderer.image { context in
                context.cgContext.translateBy(x: -frame.minX, y: -frame.minY)
                drawn = window.drawHierarchy(in: window.bounds, afterScreenUpdates: false)
            }
            guard drawn else { return nil }
            content = UIImageView(image: image)
        }
        startingCenter = CGPoint(x: frame.midX, y: frame.midY)
        startingTouch = start
        super.init(frame: frame)
        isUserInteractionEnabled = false
        accessibilityElementsHidden = true
        content.frame = bounds
        content.autoresizingMask = [.flexibleWidth, .flexibleHeight]
        content.layer.cornerRadius = 18
        content.layer.masksToBounds = true
        addSubview(content)
        layer.zPosition = 1
        layer.shadowPath = UIBezierPath(roundedRect: bounds, cornerRadius: 18).cgPath
        layer.shadowColor = UIColor.black.cgColor
        layer.shadowOffset = CGSize(width: 0, height: 7)
        layer.shadowRadius = 12
        layer.shadowOpacity = 0.24
    }

    @available(*, unavailable)
    required init?(coder: NSCoder) { fatalError() }

    func raise() {
        // Reduce Motion keeps direct finger tracking, but skips pop/scale animation.
        guard !UIAccessibility.isReduceMotionEnabled else { return }
        UIView.animate(withDuration: 0.16, delay: 0, options: [.allowUserInteraction, .beginFromCurrentState, .curveEaseOut]) {
            self.transform = CGAffineTransform(scaleX: 1.045, y: 1.045)
        }
    }

    func follow(_ touch: CGPoint) {
        center = CGPoint(
            x: startingCenter.x + touch.x - startingTouch.x,
            y: startingCenter.y + touch.y - startingTouch.y
        )
    }
}

private struct CardReorderInstaller: UIViewRepresentable {
    let card: HomeCard
    let owner: UUID
    let siblings: [HomeCard]
    let move: (HomeCard, HomeCard) -> Void

    func makeUIView(context: Context) -> ReorderInstallView {
        let view = ReorderInstallView()
        view.card = card
        view.owner = owner
        return view
    }

    func updateUIView(_ uiView: ReorderInstallView, context: Context) {
        uiView.card = card
        uiView.owner = owner
        uiView.siblings = siblings
        uiView.move = move
        uiView.publish()
    }

    func sizeThatFits(_ proposal: ProposedViewSize, uiView: ReorderInstallView, context: Context) -> CGSize? {
        CGSize(width: proposal.width ?? 0, height: proposal.height ?? 0)
    }
}

private final class ReorderInstallView: UIView {
    var card: HomeCard = .sleep
    var owner: UUID?
    var siblings: [HomeCard] = []
    var move: (HomeCard, HomeCard) -> Void = { _, _ in }

    override init(frame: CGRect) {
        super.init(frame: frame)
        isUserInteractionEnabled = false
        backgroundColor = .clear
    }

    @available(*, unavailable)
    required init?(coder: NSCoder) { fatalError() }

    override func didMoveToWindow() {
        super.didMoveToWindow()
        publish()
    }

    override func layoutSubviews() {
        super.layoutSubviews()
        publish()
    }

    func publish() {
        WindowReorder.shared.register(self)
        if let window { WindowReorder.shared.install(on: window) }
    }

    func visibleFrame(in window: UIWindow) -> CGRect? {
        guard self.window === window else { return nil }
        let host: UIView?
        if bounds.height > 8 {
            host = self
        } else if let parent = superview, parent.bounds.height > 40, parent.bounds.height < 240 {
            host = parent
        } else {
            host = nil
        }
        guard let host, host.bounds.width > 8 else { return nil }
        var frame = host.convert(host.bounds, to: window).intersection(window.bounds)
        var ancestor = host.superview
        while let view = ancestor, view !== window {
            if view is UIScrollView {
                frame = frame.intersection(view.convert(view.bounds, to: window))
            }
            ancestor = view.superview
        }
        return frame.width > 8 && frame.height > 8 ? frame : nil
    }
}

#if DEBUG
/// Republishes the save chain so a failed UI assertion can show baby, context, draft, and who closed the sheet.
private struct SaveTraceProbe: View {
    @ObservedObject private var trace = SaveTrace.shared
    let babyID: String
    let contextID: String

    var body: some View {
        Text(trace.summary)
            .frame(width: 1, height: 1)
            .opacity(0.01)
            .accessibilityIdentifier("save-trace")
            .accessibilityLabel("\(trace.summary) todayBaby=\(babyID) todayCtx=\(contextID)")
    }
}
#endif

#Preview {
    NavigationStack {
        TodayView(baby: PreviewData.baby, day: Calendar.current.startOfDay(for: .now))
    }
    .previewEnvironment()
}
