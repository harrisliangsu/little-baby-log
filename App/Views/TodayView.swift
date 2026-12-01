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

    @Environment(\.managedObjectContext) private var context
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
    /// Same widget URL delivered twice (cold start plus a second open) must not stack another sheet.
    @State private var openedLinkAt: (key: String, date: Date)?
    @State private var feedback = 0
    @State private var timelineCard: HomeCard?
    @State private var showingCatalog = false
    @State private var catalogSelection: RecordCatalogSheet.Selection?
    @AppStorage(AIPreferences.enabledKey) private var aiEnabled = false
    @State private var showAIDraft = false
    @State private var showHomeCards = false
    @State private var reorderOwner = UUID()
    @State private var reminderCard: HomeCard?
    @State private var timerWriteError: String?
    /// Relative labels refresh on a timer. The list itself is not a TimelineView:
    /// wrapping it rebuilt the whole scroll view, and the bottom section only appeared
    /// once that rebuild was already under way.
    @State private var now = Date()
    /// Bumps when the store saves, so the cards re-read the context the form just wrote.
    @State private var savedRecords = 0
    /// Rollup taken from that re-read. The list was still showing the snapshot from before the sheet closed.
    @State private var displayedCare: CareRollup?

    init(baby: Baby, day: Date, link: Binding<DeepLink?> = .constant(nil), isTabActive: Bool = true) {
        _baby = ObservedObject(wrappedValue: baby)
        self.day = day
        self.isTabActive = isTabActive
        _link = link
        _running = FetchRequest(fetchRequest: LogEvent.requestRunning(baby: baby))
        _allEvents = FetchRequest(fetchRequest: LogEvent.requestAll(baby: baby))
    }

    private var layout: BabyHomeLayout {
        guard let id = baby.uuid else { return BabyHomeLayout() }
        let data = layoutJSON.isEmpty ? nil : Data(layoutJSON.utf8)
        return HomeLayoutStore.load(babyID: id, from: data)
    }

    private var runningNursing: LogEvent? {
        running.first(where: { $0.kind == .breastfeed })
    }

    /// The form's own refetch already saw the new row. `FetchedResults` under a sheet can keep the previous snapshot.
    private var loggedEvents: [LogEvent] {
        _ = savedRecords
        return (try? context.fetch(LogEvent.requestAll(baby: baby))) ?? Array(allEvents)
    }

    private var allowsReorder: Bool {
        isTabActive && editor == nil && nursing == nil && !feedChoice
            && timelineCard == nil && !showingCatalog && !showAIDraft && !showHomeCards && reminderCard == nil
    }

    var body: some View {
        let care = displayedCare ?? CareRollup.make(events: loggedEvents, now: now)
        List {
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
                    ForEach(layout.recordCards) { card in
                        ReorderableRecordCard(
                            card: card,
                            detailed: layout.isDetailed(card),
                            care: care,
                            now: now,
                            savedRecords: savedRecords,
                            siblings: layout.recordCards,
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
                    Text(layout.recordCards.map(\.rawValue).joined(separator: ","))
                        .frame(width: 1, height: 1)
                        .accessibilityIdentifier("home-card-order")
                    }
                }
                .themedSection()

                UpNextView(baby: baby, now: now)
            }
            .themedList()
            .id(day)
            .onReceive(Timer.publish(every: 30, on: .main, in: .common).autoconnect()) { now = $0 }
        .navigationTitle(baby.displayName)
        .background(alignment: .topLeading) {
            SaveTraceProbe(babyID: SaveTrace.babyID(baby.uuid), contextID: SaveTrace.contextID(context))
        }
        .navigationBarTitleDisplayMode(.inline)
        .systemBarChrome()
        .toolbar {
            ToolbarItem(placement: .principal) {
                HStack(spacing: 8) {
                    SavedBabyAvatar(id: baby.uuid, size: 40)
                    Text(baby.displayName)
                        .font(.headline)
                        .lineLimit(1)
                        .truncationMode(.tail)
                }
                .accessibilityAddTraits(.isHeader)
                .accessibilityIdentifier("today-baby-title")
            }
            ToolbarItem(placement: .topBarTrailing) {
                BabySwitcherMenu()
            }
            if aiEnabled, AIRuntime.access().maySend {
                ToolbarItem(placement: .topBarTrailing) {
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
                            .foregroundStyle(Color.accentColor)
                            .padding(4)
                    }
                    .accessibilityLabel(language == .zh ? "AI 对话" : "AI chat")
                    .accessibilityIdentifier("ai-record-draft")
                }
            }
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
        .onAppear { WindowReorder.shared.setActive(allowsReorder, owner: reorderOwner) }
        .onChange(of: allowsReorder) { _, active in
            WindowReorder.shared.setActive(active, owner: reorderOwner)
        }
        .onDisappear { WindowReorder.shared.setActive(false, owner: reorderOwner) }
        .sensoryFeedback(.success, trigger: feedback)
        .alert(language == .zh ? "无法更新计时" : "Couldn't update the timer",
               isPresented: Binding(get: { timerWriteError != nil }, set: { if !$0 { timerWriteError = nil } })) {
            Button(language == .zh ? "好" : "OK", role: .cancel) {}
        } message: {
            Text(timerWriteError ?? "")
        }
        .onChange(of: link, initial: true) { _, newLink in
            guard let newLink else { return }
            link = nil
            open(newLink)
        }
        .onReceive(NotificationCenter.default.publisher(for: .NSManagedObjectContextDidSave, object: context)) { _ in
            savedRecords += 1
        }
        .onChange(of: savedRecords) { _, _ in
            let rows = (try? context.fetch(LogEvent.requestAll(baby: baby))) ?? []
            let fresh = CareRollup.make(events: rows, now: .now)
            displayedCare = fresh
            let formula = fresh.lastFormulaML.map { String(Int($0)) } ?? "nil"
            let breast = fresh.lastBreastSeconds.map { String(Int($0)) } ?? "nil"
            SaveTrace.shared.record("todayFetch rows=\(rows.count) formula=\(formula) breast=\(breast)")
        }
        .sheet(item: $editor, onDismiss: { savedRecords += 1 }) { target in
            EventEditorView(baby: baby, target: target)
                .interactiveDismissDisabled(true)
                .adoptedAppearance()
        }
        .sheet(isPresented: $feedChoice) {
            FeedingMethodSheet(babyName: baby.displayName) { card in
                feedChoice = false
                DispatchQueue.main.async { editor = .card(card) }
            }
            .adoptedAppearance()
        }
        .sheet(item: $nursing) { item in
            BreastTimerView(event: item.event, suggestedSide: item.suggestedSide)
                .adoptedAppearance()
        }
        .navigationDestination(item: $timelineCard) { card in
            CategoryTimelineView(baby: baby, card: card)
        }

    }

    // MARK: Actions

    /// `littlebabylog://` links from widgets: the editor for a kind, or the nursing timer.
    private func open(_ link: DeepLink) {
        if let kind = StartRouting.composer(for: link) {
            let key = link.url.absoluteString
            if let opened = openedLinkAt, opened.key == key, Date().timeIntervalSince(opened.date) < 1.5 {
                return
            }
            openedLinkAt = (key, .now)
            presentComposer(kind)
            return
        }
        let present: () -> Void
        switch link {
        case .today:
            return
        case .start:
            return
        case .timeline(let card, _):
            present = { timelineCard = card }
        case .nursing, .log(.breastfeed, _):
            present = { startNursing() }
        case .log(let kind, _):
            present = { editor = .new(kind) }
        }
        if editor != nil || nursing != nil {
            // Replace whatever sheet is up; SwiftUI can't swap one sheet for another in a single update.
            editor = nil
            nursing = nil
            DispatchQueue.main.async(execute: present)
        } else {
            present()
        }
    }

    private func presentComposer(_ kind: WidgetComposerKind) {
        let present: () -> Void = {
            switch kind {
            case .feedingChoice:
                feedChoice = true
            case .editor(let card):
                editor = .card(card)
            }
        }
        if editor != nil || feedChoice || nursing != nil {
            editor = nil
            feedChoice = false
            nursing = nil
            DispatchQueue.main.async(execute: present)
        } else {
            present()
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
        editor = .card(card)
    }

    private func wake(_ event: LogEvent) {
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
        let eventID = event.objectID
        let ownerID = baby.objectID
        do {
            let stopped = try context.performIsolatedWrite { writer in
                let active = try writer.savedRecord(eventID, as: LogEvent.self)
                guard active.baby?.objectID == ownerID, active.isRunning,
                      active.kind == .bath || active.kind == .outing,
                      let start = active.startDate else { return false }
                active.endDate = max(Date.now, start)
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
    @ObservedObject private var reorder = WindowReorder.shared
    let card: HomeCard
    let detailed: Bool
    let care: CareRollup
    let now: Date
    let savedRecords: Int
    let siblings: [HomeCard]
    let onOpen: () -> Void
    let onAdd: () -> Void
    let move: (HomeCard, HomeCard) -> Void

    var body: some View {
        CareCardRow(
            card: card,
            prominent: true,
            detailed: detailed,
            care: care,
            now: now,
            onOpen: {
                guard !reorder.blocksActivation(of: card) else { return }
                onOpen()
            },
            onAdd: {
                guard !reorder.blocksActivation(of: card) else { return }
                onAdd()
            }
        )
        // Keep the original slot for hit-testing; a non-interactive window
        // preview floats above sibling rows and follows the drag.
        .opacity(reorder.liftedCard == card ? 0.20 : 1)
        .id("\(card.id)-\(savedRecords)")
        .background {
            CardReorderInstaller(card: card, siblings: siblings, move: move)
        }
        .listRowInsets(EdgeInsets(top: 6, leading: 12, bottom: 6, trailing: 12))
        .listRowBackground(Color.clear)
    }
}

/// Sees the long-press drag from the window, because a row-level drag never receives the XCTest touch.
private final class WindowReorder: NSObject, ObservableObject, UIGestureRecognizerDelegate {
    static let shared = WindowReorder()
    @Published private(set) var liftedCard: HomeCard?
    private var preview: LiftedRecordPreview?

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
    var siblings: [HomeCard] = []
    var move: (HomeCard, HomeCard) -> Void = { _, _ in }
    private final class RowReference {
        weak var view: ReorderInstallView?
        init(_ view: ReorderInstallView) { self.view = view }
    }

    private var rows: [HomeCard: RowReference] = [:]

    func register(_ row: ReorderInstallView) {
        if row.window != nil {
            rows[row.card] = RowReference(row)
        } else if rows[row.card]?.view === row {
            rows[row.card] = nil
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
            start = point
            last = point
            source = card(at: start, in: window)
            if let source {
                holdScroll(at: start, in: window)
                showPreview(for: source, in: window)
            }
        case .changed:
            preview?.follow(last)
        case .ended:
            recordRelease()
            let drop = point == .zero ? last : point
            commit(drop: drop, in: window)
            clearDrag()
        case .cancelled, .failed:
            clearDrag()
        default:
            break
        }
    }

    private func showPreview(for card: HomeCard, in window: UIWindow) {
        guard let frame = rows[card]?.view?.visibleFrame(in: window),
              let lifted = LiftedRecordPreview(frame: frame, start: start, in: window) else { return }
        preview = lifted
        window.addSubview(lifted)
        liftedCard = card
        lifted.raise()
    }

    private func clearDrag() {
        recordRelease()
        source = nil
        preview?.layer.removeAllAnimations()
        preview?.removeFromSuperview()
        preview = nil
        if liftedCard != nil { liftedCard = nil }
        releaseScroll()
    }

    private func commit(drop: CGPoint, in window: UIWindow?) {
        guard let source else { return }
        defer { self.source = nil }
        let movedUp = drop.y < start.y - 24
        let movedDown = drop.y > start.y + 24
        guard movedUp || movedDown else { return }
        let target = card(at: drop, in: window) ?? neighbor(of: source, movingUp: movedUp)
        if let target, target != source {
            move(source, target)
        }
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

    private func neighbor(of card: HomeCard, movingUp: Bool) -> HomeCard? {
        guard let index = siblings.firstIndex(of: card) else { return nil }
        let next = movingUp ? index - 1 : index + 1
        guard siblings.indices.contains(next) else { return nil }
        return siblings[next]
    }

    /// The card under the finger: our row frame first, then a summary button in the window.
    private func card(at point: CGPoint, in window: UIWindow?) -> HomeCard? {
        guard let window else { return nil }
        // List scrolling can move a row without relaying a layout change to its representable.
        let hits = rows.compactMap { entry -> (card: HomeCard, area: CGFloat)? in
            guard let frame = entry.value.view?.visibleFrame(in: window), frame.contains(point) else { return nil }
            return (entry.key, frame.width * frame.height)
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
    let siblings: [HomeCard]
    let move: (HomeCard, HomeCard) -> Void

    func makeUIView(context: Context) -> ReorderInstallView {
        let view = ReorderInstallView()
        view.card = card
        return view
    }

    func updateUIView(_ uiView: ReorderInstallView, context: Context) {
        uiView.card = card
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
        WindowReorder.shared.siblings = siblings
        WindowReorder.shared.move = move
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

#Preview {
    NavigationStack {
        TodayView(baby: PreviewData.baby, day: Calendar.current.startOfDay(for: .now))
    }
    .previewEnvironment()
}
