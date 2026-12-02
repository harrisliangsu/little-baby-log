import Foundation
import Testing
@testable import BabyLogKit

struct ExternalEntryTests {
    @Test func backgroundTapUsesFirstVisibleCardWhileTheRowURLKeepsItsOwnKind() {
        let baby = UUID()
        for size in [WidgetSize.small, .medium, .large] {
            let first = StartRouting.boardBackground(cards: [.memo, .wet, .formula], size: size, babyID: baby)
            #expect(first == .start(.wet, babyID: baby))
            let row = DeepLink.start(.formula, babyID: baby)
            #expect(DeepLink(url: row.url) == .start(.formula, babyID: baby))
        }
        #expect(StartRouting.boardBackground(cards: [.wet], size: .small, babyID: nil) == nil)
        #expect(StartRouting.boardBackground(cards: [], size: .small, babyID: baby) == .today(babyID: baby))
    }

    @Test func notificationBodyAndLogActionHaveDistinctReadOnlyDestinations() {
        let baby = UUID()
        var info = [ReminderUserInfoKey.babyID: baby.uuidString, ReminderUserInfoKey.card: HomeCard.wet.rawValue]
        #expect(ReminderTapRouting.destination(info: info, openRecord: false) == .timeline(.wet, babyID: baby))
        #expect(ReminderTapRouting.destination(info: info, openRecord: true) == .start(.wet, babyID: baby))
        info[ReminderUserInfoKey.card] = "no-longer-a-card"
        #expect(ReminderTapRouting.destination(info: info, openRecord: true) == .today(babyID: baby))
        info[ReminderUserInfoKey.babyID] = "no-longer-an-id"
        info[ReminderUserInfoKey.card] = HomeCard.wet.rawValue
        #expect(ReminderTapRouting.destination(info: info, openRecord: true) == .today(babyID: nil))
    }
}
