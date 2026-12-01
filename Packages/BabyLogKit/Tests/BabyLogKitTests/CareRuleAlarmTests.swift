import Foundation
import Testing
@testable import BabyLogKit

struct CareRuleAlarmTests {
    @Test func oldRulesDefaultToNotificationsAndOptInRoundTrips() throws {
        var rule = CareRuleTemplate.daily(text: "Reminder")
        let oldData = try JSONEncoder().encode(rule)
        let oldJSON = try #require(JSONSerialization.jsonObject(with: oldData) as? [String: Any])
        #expect(oldJSON["systemAlarmEnabled"] == nil)
        #expect(try JSONDecoder().decode(CareRule.self, from: oldData).wantsSystemAlarm == false)

        rule.wantsSystemAlarm = true
        let updated = try JSONDecoder().decode(CareRule.self, from: JSONEncoder().encode(rule))
        #expect(updated.wantsSystemAlarm)
        #expect(updated.id == rule.id)
    }

    @Test func nativeOptInSharesRuleIdentityAndDailyQuietHoursStillApply() throws {
        let calendar = try #require(Calendar(identifier: .gregorian).settingTimeZone("UTC"))
        let now = Date(timeIntervalSince1970: 1_700_000_000)
        var rule = CareRuleTemplate.daily(minutesOfDay: 23 * 60, text: "Reminder")
        rule.quietHours = QuietHours(startMinutes: 22 * 60, endMinutes: 7 * 60)
        let babyID = UUID()
        func plan(_ rule: CareRule) -> [ReminderRequest] {
            let baby = ReminderBaby(id: babyID, name: "Test", settings: BabyReminderSettings(rules: [rule]), lastFeed: nil)
            return CareRulePlanner.requests(for: baby, now: now, calendar: calendar)
        }

        let original = try #require(plan(rule).first)
        rule.wantsSystemAlarm = true
        let changed = try #require(plan(rule).first)
        #expect(!original.prefersSystemAlarm)
        #expect(changed.prefersSystemAlarm)
        #expect(changed.identifier == original.identifier)
        #expect(changed.correspondingRuleIdentifier == original.identifier)
        #expect(changed.trigger == .daily(hour: 7, minute: 0))

        let snooze = try #require(ReminderPlanner.snooze(
            title: changed.title, body: changed.body, categoryIdentifier: changed.categoryIdentifier,
            urgency: changed.urgency, userInfo: changed.userInfo, now: now
        ))
        #expect(!snooze.prefersSystemAlarm)
        #expect(snooze.correspondingRuleIdentifier == changed.identifier)

        rule.isEnabled = false
        #expect(plan(rule).isEmpty)
    }
}

private extension Calendar {
    func settingTimeZone(_ id: String) -> Calendar? {
        guard let zone = TimeZone(identifier: id) else { return nil }
        var result = self
        result.timeZone = zone
        return result
    }
}
