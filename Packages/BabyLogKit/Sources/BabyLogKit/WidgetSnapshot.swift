import CoreData
import Foundation

/// Everything the Home Screen / Lock Screen widgets need, as plain values.
///
/// The app is the only process that opens Core Data. After every save it builds one of these for every
/// baby and writes it as JSON into the App Group container; the widget extension only ever reads the JSON.
/// Times are absolute dates so the widget can render live clocks (`Text(timerInterval:)`, `.relative`)
/// without being reloaded.
public struct WidgetSnapshot: Codable, Equatable, Sendable {
    public static let fileName = "widget-snapshot.json"

    public var generatedAt: Date
    /// The app's current baby; the default for widgets that aren't configured for a specific baby.
    public var selectedBabyID: UUID?
    public var volumeUnit: VolumeUnit
    /// Resolved in-app language (`zh` or `en`) at the time the snapshot was written. Nil in older files, which the widget treats as Chinese.
    public var languageCode: String?
    public var babies: [BabySummary]

    public init(
        generatedAt: Date = .now,
        selectedBabyID: UUID? = nil,
        volumeUnit: VolumeUnit = .milliliters,
        languageCode: String? = nil,
        babies: [BabySummary] = []
    ) {
        self.generatedAt = generatedAt
        self.selectedBabyID = selectedBabyID
        self.volumeUnit = volumeUnit
        self.languageCode = languageCode
        self.babies = babies
    }

    public var resolvedLanguage: ResolvedLanguage {
        languageCode == ResolvedLanguage.en.rawValue ? .en : .zh
    }

    public struct BabySummary: Codable, Equatable, Sendable, Identifiable {
        public var id: UUID
        public var name: String
        /// Latest breastfeed or bottle (finished or running).
        public var lastFeed: Feed?
        /// The other side of the latest finished nursing session.
        public var nextSide: BreastSide?
        public var lastDiaperAt: Date?
        public var lastDiaperKind: DiaperKind?
        /// End of the latest finished sleep.
        public var lastSleepEndedAt: Date?
        public var runningSleepStartedAt: Date?
        public var runningSleepEventID: UUID?
        public var runningNursing: Nursing?
        public var today: Today
        /// The next nap window or bedtime. Absent in snapshots written by older versions, and while asleep.
        public var nextSleep: NextSleep?
        /// When the next feed is likely. Absent in snapshots written by older versions.
        public var nextFeed: NextFeed?
        /// Today and rolling-24-hour care counts. Nil in snapshots written before this field existed.
        public var care: CareRollup?
        /// Newest records, for the large widget. Nil in older snapshot files.
        public var recent: [RecentCare]?
        /// The next reminder this phone has scheduled. Nil when the user has not set one, and never a predicted feed.
        public var nextReminder: SnapshotReminder?

        public init(
            id: UUID,
            name: String,
            lastFeed: Feed? = nil,
            nextSide: BreastSide? = nil,
            lastDiaperAt: Date? = nil,
            lastDiaperKind: DiaperKind? = nil,
            lastSleepEndedAt: Date? = nil,
            runningSleepStartedAt: Date? = nil,
            runningSleepEventID: UUID? = nil,
            runningNursing: Nursing? = nil,
            today: Today = Today(),
            nextSleep: NextSleep? = nil,
            nextFeed: NextFeed? = nil,
            care: CareRollup? = nil,
            recent: [RecentCare]? = nil,
            nextReminder: SnapshotReminder? = nil
        ) {
            self.id = id
            self.name = name
            self.lastFeed = lastFeed
            self.nextSide = nextSide
            self.lastDiaperAt = lastDiaperAt
            self.lastDiaperKind = lastDiaperKind
            self.lastSleepEndedAt = lastSleepEndedAt
            self.runningSleepStartedAt = runningSleepStartedAt
            self.runningSleepEventID = runningSleepEventID
            self.runningNursing = runningNursing
            self.today = today
            self.nextSleep = nextSleep
            self.nextFeed = nextFeed
            self.care = care
            self.recent = recent
            self.nextReminder = nextReminder
        }
    }

    /// A sleep prediction as absolute times, so the widget can show it without any reloads.
    public struct NextSleep: Codable, Equatable, Sendable {
        public var kind: SleepPrediction.Kind
        public var start: Date
        public var end: Date

        public init(kind: SleepPrediction.Kind, start: Date, end: Date) {
            self.kind = kind
            self.start = start
            self.end = end
        }

        public init(_ prediction: SleepPrediction) {
            self.init(kind: prediction.kind, start: prediction.window.start, end: prediction.window.end)
        }

        public var centre: Date { start.addingTimeInterval(end.timeIntervalSince(start) / 2) }

        /// Widgets stop showing a prediction this long after its window closed (an hour of "overdue" at most).
        public var expiresAt: Date { end.addingTimeInterval(WidgetSnapshot.predictionGrace) }
    }

    public struct NextFeed: Codable, Equatable, Sendable {
        public var start: Date
        public var end: Date

        public init(start: Date, end: Date) {
            self.start = start
            self.end = end
        }

        public init(_ prediction: FeedPrediction) {
            self.init(start: prediction.around.start, end: prediction.around.end)
        }

        public var centre: Date { start.addingTimeInterval(end.timeIntervalSince(start) / 2) }
        public var expiresAt: Date { end.addingTimeInterval(WidgetSnapshot.predictionGrace) }
    }

    static let predictionGrace: TimeInterval = 60 * 60

    public struct Feed: Codable, Equatable, Sendable {
        public var startedAt: Date
        public var kind: EventKind
        /// Via `EventDescriber`, e.g. "L 8m · R 6m" or "120 ml formula".
        public var detail: String
        /// When the feed finished; nil while a nursing timer is running. "Fed 2h ago" counts from here
        /// (like the Today screen does), falling back to `startedAt`.
        public var endedAt: Date?

        public init(startedAt: Date, kind: EventKind, detail: String, endedAt: Date? = nil) {
            self.startedAt = startedAt
            self.kind = kind
            self.detail = detail
            self.endedAt = endedAt
        }

        /// The moment "time since the last feed" counts from.
        public var referenceDate: Date { endedAt ?? startedAt }
    }

    public struct Nursing: Codable, Equatable, Sendable {
        public var startedAt: Date
        public var eventID: UUID?
        /// Banked (paused) seconds per side.
        public var leftSeconds: TimeInterval
        public var rightSeconds: TimeInterval
        public var activeSide: BreastSide?
        public var activeSideStartedAt: Date?

        public init(
            startedAt: Date,
            eventID: UUID? = nil,
            leftSeconds: TimeInterval = 0,
            rightSeconds: TimeInterval = 0,
            activeSide: BreastSide? = nil,
            activeSideStartedAt: Date? = nil
        ) {
            self.startedAt = startedAt
            self.eventID = eventID
            self.leftSeconds = leftSeconds
            self.rightSeconds = rightSeconds
            self.activeSide = activeSide
            self.activeSideStartedAt = activeSideStartedAt
        }

        public func seconds(_ side: BreastSide, at now: Date) -> TimeInterval {
            var seconds = side == .left ? leftSeconds : rightSeconds
            if activeSide == side, let started = activeSideStartedAt {
                seconds += max(0, now.timeIntervalSince(started))
            }
            return seconds
        }

        public func total(at now: Date) -> TimeInterval {
            seconds(.left, at: now) + seconds(.right, at: now)
        }

        /// `Text(timerInterval: referenceStart...end)` shows the live total, but only while a side is
        /// active. Paused timers have no reference (show `total(at:)` as static text instead).
        public var liveTotalReferenceStart: Date? {
            guard activeSide != nil, let started = activeSideStartedAt else { return nil }
            return started.addingTimeInterval(-(leftSeconds + rightSeconds))
        }
    }

    public struct Today: Codable, Equatable, Sendable {
        public var feeds: Int
        public var diapers: Int
        public var sleep: TimeInterval

        public init(feeds: Int = 0, diapers: Int = 0, sleep: TimeInterval = 0) {
            self.feeds = feeds
            self.diapers = diapers
            self.sleep = sleep
        }
    }

    // MARK: Lookup

    /// The baby a widget should show: the configured one, else the app's current one, else the first.
    public func baby(id: UUID?) -> BabySummary? {
        if let id, let match = babies.first(where: { $0.id == id }) { return match }
        if let selectedBabyID, let match = babies.first(where: { $0.id == selectedBabyID }) { return match }
        return babies.first
    }

    /// Equal apart from `generatedAt`; used to skip rewriting the file and reloading timelines.
    public func isEquivalent(to other: WidgetSnapshot) -> Bool {
        var copy = other
        copy.generatedAt = generatedAt
        return copy == self
    }

    // MARK: Building

    /// Builds a snapshot from the store. Safe to call from any thread: fetching runs on `context`'s queue,
    /// and `babies` must belong to `context`.
    public static func make(
        babies: [Baby],
        context: NSManagedObjectContext,
        selectedBabyID: UUID?,
        volumeUnit: VolumeUnit,
        unitSystem: UnitSystem,
        languageCode: String? = nil,
        now: Date = .now
    ) -> WidgetSnapshot {
        let describer = EventDescriber(volumeUnit: volumeUnit, unitSystem: unitSystem)
        var summaries: [BabySummary] = []
        context.performAndWait {
            let calendar = Calendar.current
            let startOfDay = calendar.startOfDay(for: now)
            let endOfDay = calendar.date(byAdding: .day, value: 1, to: startOfDay) ?? startOfDay.addingTimeInterval(86_400)
            let today = DateInterval(start: startOfDay, end: max(endOfDay, startOfDay))

            for baby in babies where !baby.isDeleted {
                guard let id = baby.uuid else { continue }

                func first(_ request: NSFetchRequest<LogEvent>) -> LogEvent? {
                    (try? context.fetch(request))?.first
                }

                var summary = BabySummary(id: id, name: baby.displayName)

                if let feed = first(LogEvent.requestLatest(baby: baby, kinds: [.breastfeed, .bottle])),
                   let start = feed.startDate {
                    summary.lastFeed = Feed(
                        startedAt: start,
                        kind: feed.kind,
                        detail: describer.summary(for: feed, now: now),
                        endedAt: feed.endDate
                    )
                }
                summary.nextSide = first(LogEvent.requestLatest(baby: baby, kinds: [.breastfeed], finishedOnly: true))?
                    .lastSide?.other

                if let diaper = first(LogEvent.requestLatest(baby: baby, kinds: [.diaper])) {
                    summary.lastDiaperAt = diaper.startDate
                    summary.lastDiaperKind = diaper.diaperKind
                }
                summary.lastSleepEndedAt = first(LogEvent.requestLatest(baby: baby, kinds: [.sleep], finishedOnly: true))?.endDate

                let running = (try? context.fetch(LogEvent.requestRunning(baby: baby))) ?? []
                if let sleep = running.first(where: { $0.kind == .sleep }) {
                    summary.runningSleepStartedAt = sleep.startDate
                    summary.runningSleepEventID = sleep.uuid
                }
                if let nursing = running.first(where: { $0.kind == .breastfeed }), let start = nursing.startDate {
                    summary.runningNursing = Nursing(
                        startedAt: start,
                        eventID: nursing.uuid,
                        leftSeconds: nursing.leftSeconds,
                        rightSeconds: nursing.rightSeconds,
                        activeSide: nursing.activeSide,
                        activeSideStartedAt: nursing.activeSideStartedAt
                    )
                }

                let events = (try? context.fetch(LogEvent.requestOverlapping(baby: baby, from: startOfDay))) ?? []
                let day = DaySummary(events: events, interval: today, now: now)
                summary.today = Today(feeds: day.feedCount, diapers: day.diaperCount, sleep: day.sleep)
                let all = (try? context.fetch(LogEvent.requestAll(baby: baby))) ?? []
                summary.care = CareRollup.make(events: all, now: now, calendar: calendar)
                summary.recent = RecentCare.rows(from: Array(all.prefix(12)), now: now)

                // Predictions only change when the logs do, so they ride along in the snapshot. A sleep window
                // counted from "now" (no wake-up logged) would shift on every rewrite, so it is left out.
                let predictions = PredictionInputs.predictions(for: baby, in: context, now: now, calendar: calendar)
                if let sleep = predictions.sleep, sleep.lastWake != nil { summary.nextSleep = NextSleep(sleep) }
                if let feed = predictions.feed { summary.nextFeed = NextFeed(feed) }

                summaries.append(summary)
            }
        }
        return WidgetSnapshot(
            generatedAt: now,
            selectedBabyID: selectedBabyID,
            volumeUnit: volumeUnit,
            languageCode: languageCode,
            babies: summaries
        )
    }

    // MARK: File I/O

    private static func encoder() -> JSONEncoder {
        let encoder = JSONEncoder()
        encoder.outputFormatting = [.sortedKeys]
        return encoder
    }

    /// nil when the file is missing or unreadable.
    public static func read(from url: URL) -> WidgetSnapshot? {
        guard let data = try? Data(contentsOf: url) else { return nil }
        return try? JSONDecoder().decode(WidgetSnapshot.self, from: data)
    }

    /// Atomic, so a widget never sees a half-written file.
    public func write(to url: URL) throws {
        let data = try Self.encoder().encode(self)
        try data.write(to: url, options: .atomic)
    }
}
