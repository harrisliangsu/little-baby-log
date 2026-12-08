import CoreData
import Foundation

/// Core Data adapter: reads each baby's latest feed (nursing or bottle) and pairs it with the stored settings.
/// A baby with the nap-window reminder on also brings the recent sleeps and birth date `SleepPredictor` needs.
public enum ReminderInputs {
    /// One `ReminderBaby` per baby in `context`, oldest first.
    public static func load(
        in context: NSManagedObjectContext,
        settings store: ReminderSettingsStore = ReminderSettingsStore(),
        now: Date = Date()
    ) -> [ReminderBaby] {
        let settingsByBaby = store.all()
        var result: [ReminderBaby] = []
        context.performAndWait {
            let request = Baby.fetchRequest()
            request.sortDescriptors = [NSSortDescriptor(key: "createdAt", ascending: true)]
            let babies = (try? context.fetch(request)) ?? []
            for baby in babies {
                guard let id = baby.uuid else { continue }
                let settings = settingsByBaby[id] ?? BabyReminderSettings()
                // Sleeps are only read when the nap reminder needs them.
                let napInputs = settings.napWindow.isEnabled && baby.birthDate != nil
                let records = stamps(of: baby, in: context)
                result.append(ReminderBaby(
                    id: id,
                    name: baby.displayName,
                    settings: settings,
                    lastFeed: lastFeed(of: baby, in: context),
                    birthDate: napInputs ? baby.birthDate : nil,
                    sleeps: napInputs ? PredictionInputs.load(for: baby, in: context, now: now).sleeps : [],
                    stamps: records.cards,
                    anyFeed: records.anyFeed
                ))
            }
        }
        return result
    }

    private static func isUnstartedBreastPlaceholder(_ event: LogEvent, start: Date) -> Bool {
        event.kind == .breastfeed && event.endDate == nil && event.lastSide == nil
            && event.activeSide == nil && event.totalBreastSeconds(at: start) == 0
    }

    /// The newest feed by start time. A running nursing session that hasn't started either side yet (the timer
    /// screen's placeholder) isn't a feed.
    static func lastFeed(of baby: Baby, in context: NSManagedObjectContext) -> LastFeed? {
        let request = LogEvent.requestAll(baby: baby, kinds: [.breastfeed, .bottle])
        request.fetchLimit = 5
        let events = (try? context.fetch(request)) ?? []
        for event in events {
            guard let start = event.startDate else { continue }
            if isUnstartedBreastPlaceholder(event, start: start) { continue }
            return LastFeed(
                start: start,
                // A bottle is over the moment it's logged; only a nursing timer can still be running.
                end: event.kind == .bottle ? (event.endDate ?? start) : event.endDate,
                kind: event.kind,
                lastSide: event.kind == .breastfeed ? event.lastSide : nil
            )
        }
        return nil
    }

    /// Newest stamp for each home card, plus the newest nursing or bottle.
    static func stamps(of baby: Baby, in context: NSManagedObjectContext) -> (cards: [HomeCard: RecordStamp], anyFeed: RecordStamp?) {
        let recentLimit = 300
        let request = LogEvent.requestAll(baby: baby)
        request.fetchLimit = recentLimit
        let events = (try? context.fetch(request)) ?? []
        var cards: [HomeCard: RecordStamp] = [:]
        var anyFeed: RecordStamp?
        for event in events {
            guard let start = event.startDate else { continue }
            if isUnstartedBreastPlaceholder(event, start: start) { continue }
            let stamp = RecordStamp(
                start: start,
                end: event.kind == .bottle ? (event.endDate ?? start) : event.endDate
            )
            if event.kind.isFeed, anyFeed == nil { anyFeed = stamp }
            for card in HomeCard.allCases where cards[card] == nil && HomeCardMatch.matches(event, card: card) {
                cards[card] = stamp
            }
            if anyFeed != nil, cards.count == HomeCard.allCases.count { break }
        }
        // When total history exceeds 300 rows, query older infrequent kinds directly so their reminders keep a baseline.
        if events.count == recentLimit {
            if anyFeed == nil, let feed = lastFeed(of: baby, in: context) {
                anyFeed = RecordStamp(start: feed.start, end: feed.end)
            }
            for card in HomeCard.allCases where cards[card] == nil {
                if let found = latestStamp(for: card, baby: baby, in: context) {
                    cards[card] = found
                }
            }
        }
        return (cards, anyFeed)
    }

    private static func latestStamp(for card: HomeCard, baby: Baby, in context: NSManagedObjectContext) -> RecordStamp? {
        let request = LogEvent.requestAll(baby: baby, kinds: [card.eventKind])
        var subpredicates: [NSPredicate] = []
        if let existing = request.predicate { subpredicates.append(existing) }
        switch card {
        case .formula:
            subpredicates.append(NSPredicate(format: "bottleContentRaw == %@", BottleContent.formula.rawValue))
        case .breastBottle:
            subpredicates.append(NSPredicate(format: "bottleContentRaw == %@", BottleContent.breastMilk.rawValue))
        case .wet:
            subpredicates.append(NSPredicate(format: "diaperKindRaw IN %@", [DiaperKind.wet.rawValue, DiaperKind.mixed.rawValue]))
        case .dirty:
            subpredicates.append(NSPredicate(format: "diaperKindRaw IN %@", [DiaperKind.dirty.rawValue, DiaperKind.mixed.rawValue]))
        case .diaperChange:
            subpredicates.append(NSPredicate(format: "diaperKindRaw == %@", DiaperKind.dry.rawValue))
        default:
            break
        }
        request.predicate = NSCompoundPredicate(andPredicateWithSubpredicates: subpredicates)
        request.fetchLimit = card == .breast ? 5 : 1
        let events = (try? context.fetch(request)) ?? []
        for event in events {
            guard let start = event.startDate else { continue }
            if isUnstartedBreastPlaceholder(event, start: start) { continue }
            guard HomeCardMatch.matches(event, card: card) else { continue }
            return RecordStamp(
                start: start,
                end: event.kind == .bottle ? (event.endDate ?? start) : event.endDate
            )
        }
        return nil
    }
}
