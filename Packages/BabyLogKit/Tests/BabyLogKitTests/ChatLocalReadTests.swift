import CoreData
import Foundation
import Testing
@testable import BabyLogKit

@MainActor
struct ChatLocalReadTests {
    private var calendar: Calendar {
        var calendar = Calendar(identifier: .gregorian)
        calendar.timeZone = TimeZone(secondsFromGMT: 0)!
        return calendar
    }
    private let now = TestSupport.utc(2026, 6, 8, 12)

    @Test func closedSchemaRecognizesEveryRecordKindWithoutAcceptingOtherTargets() throws {
        for kind in EventKind.allCases {
            let data = Data(#"{"action":"read","operation":"latest","subject":"\#(kind.rawValue)","period":"all"}"#.utf8)
            let decoded = try #require(ChatReadPlan.decodeTool(data, now: now, calendar: calendar))
            #expect(decoded.subject == .kind(kind))
        }
        for input in [
            #"{"action":"read","operation":"count","subject":"all","period":"yesterday","baby":"sibling"}"#,
            #"{"action":"delete","operation":"list","subject":"all","period":"today"}"#,
            #"{"action":"read","operation":"list","subject":"unknown","period":"all"}"#,
            #"{"action":"read","operation":"list","subject":"all","period":"2026-02-30"}"#,
            #"{"action":"read","operation":"list","subject":"all","period":"2019-01-01/2026-01-01"}"#,
            #"{"action":"read","operation":"trend","subject":"sleep","period":"all"}"#,
            #"{"action":"read","operation":"profile","subject":"medicine","period":"all"}"#
        ] {
            #expect(ChatReadPlan.decodeTool(Data(input.utf8), now: now, calendar: calendar) == nil)
        }
        for command in ["帮我记录今天喝了多少奶", "记录上次奶粉120毫升", "请记录一下上次亲喂", "log last feed 120 ml", "查看今天奶量然后记录一次喂奶"] {
            #expect(ChatReadPlan.parse(command, now: now, calendar: calendar) == nil)
        }
        #expect(ChatReadPlan.parse("查看今天的记录", now: now, calendar: calendar)?.operation == .list)
        #expect(ChatReadPlan.parse("上个月最多喝了多少奶", now: now, calendar: calendar) == nil)
    }

    @Test func dateWindowsTrackDSTAndNeverPretendAnAllTimeCountIsToday() throws {
        var local = Calendar(identifier: .gregorian)
        local.timeZone = try #require(TimeZone(identifier: "America/Los_Angeles"))
        let springDay = TestSupport.utc(2026,3,8,18)
        let plan = try #require(ChatReadPlan.parse("今天一共喝了多少水", now: springDay, calendar: local))
        let range = try #require(plan.interval)
        #expect(range.duration == 23 * 3600)
        let all = try #require(ChatReadPlan.parse("全部记录有多少条？", now: springDay, calendar: local))
        #expect(all.operation == .count && all.interval == nil)
    }

    @Test func unsupportedNumericFiltersNeverReturnAnUnfilteredCount() throws {
        let (_, context) = TestSupport.makeContext()
        let baby = Baby.create(name: "Fixture", birthDate: TestSupport.utc(2025, 1, 1), in: context)
        for amount in [80.0, 120.0] {
            let event = LogEvent.create(kind: .bottle, for: baby, start: TestSupport.utc(2026, 6, 8, 10, 30), in: context)
            event.bottleContent = .formula
            event.amountML = amount
        }
        try context.save()
        let plain = try #require(ChatReadPlan.parse("今天奶粉几次", now: now, calendar: calendar))
        let answer = try ChatLocalRead.answer(plain, baby: baby, in: context, language: .zh, now: now, calendar: calendar)
        #expect(answer.contains("共 2 条记录"))
        for s in ["今天奶粉超过100ml的有几次？", "今天10:00到11:00奶粉≥100ml有几次",
                  "how many formula records over 100 ml today", "今天奶粉100毫升以上有几次"] {
            #expect(ChatReadPlan.hasNumericConstraint(s))
            #expect(ChatMessageContext.expectsStoredFacts(s))
            #expect(!ChatMessageContext.hasWriteIntent(s))
            #expect(ChatReadPlan.parse(s, now: now, calendar: calendar) == nil)
        }
        #expect(!ChatReadPlan.hasNumericConstraint("今天10:00到11:00奶粉几次"))
    }

    @Test func exactClockRangeCountsOnlyTheSelectedHours() throws {
        let (_, context) = TestSupport.makeContext()
        let baby = Baby.create(name: "Fixture", birthDate: TestSupport.utc(2025, 1, 1), in: context)
        _ = LogEvent.create(kind: .bottle, for: baby, start: TestSupport.utc(2026, 6, 8, 10, 30), in: context)
        _ = LogEvent.create(kind: .breastfeed, for: baby, start: TestSupport.utc(2026, 6, 8, 11), in: context)
        try context.save()

        let hour = try #require(ChatReadPlan.parse("今天10点到11点喂奶几次", now: now, calendar: calendar))
        let interval = try #require(hour.interval)
        #expect(hour.operation == .count)
        #expect(interval.start == TestSupport.utc(2026, 6, 8, 10))
        #expect(interval.end == TestSupport.utc(2026, 6, 8, 11))
        let exact = try ChatLocalRead.answer(hour, baby: baby, in: context, language: .zh, now: now, calendar: calendar)
        #expect(exact.contains("10:00") && exact.contains("11:00"))
        #expect(exact.contains("共 1 条记录"))
        let all = try #require(ChatReadPlan.parse("今天喂奶几次", now: now, calendar: calendar))
        let day = try ChatLocalRead.answer(all, baby: baby, in: context, language: .zh, now: now, calendar: calendar)
        #expect(day.contains("共 2 条记录"))

        let english = ChatReadPlan.parse("today 10:00–11:00 how many feeds", now: now, calendar: calendar)
        #expect(english == hour)
        let yesterday = ChatReadPlan.followUp("那昨天呢？", previous: hour, now: now, calendar: calendar)
        #expect(yesterday?.interval?.start == TestSupport.utc(2026, 6, 7, 10))
        #expect(yesterday?.interval?.end == TestSupport.utc(2026, 6, 7, 11))

        for unsupported in ["今天上午10点到11点喂奶几次", "今天25点到27点喂奶几次", "喂奶从10点到11点有几次", "今天过去两小时内喂奶几次"] {
            #expect(ChatReadPlan.hasClockConstraint(unsupported))
            #expect(ChatReadPlan.parse(unsupported, now: now, calendar: calendar) == nil)
        }
    }

    @Test func resumedFollowUpUsesLastValidatedProviderSubjectOrClarifies() throws {
        let (_, context) = TestSupport.makeContext()
        let baby = Baby.create(name: "Fixture", birthDate: TestSupport.utc(2025, 1, 1), in: context)
        let id = try #require(baby.uuid)
        let earlier = TestSupport.utc(2026, 6, 7, 10)
        _ = LogEvent.create(kind: .bottle, for: baby, start: earlier, in: context)
        for offset in [0.0, 60.0] {
            let dirty = LogEvent.create(kind: .diaper, for: baby, start: earlier.addingTimeInterval(offset), in: context)
            dirty.diaperKind = .dirty
        }
        try context.save()

        let directory = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        defer { try? FileManager.default.removeItem(at: directory) }
        let files = AIChatHistoryFiles(directory: directory)
        var history = try files.load(for: id)
        var thread = history.active
        let feeding = "今天喂奶几次"
        let feedPlan = try #require(ChatReadPlan.parse(feeding, now: now, calendar: calendar))
        let bowel = "今天排便多少次"
        #expect(ChatReadPlan.parse(bowel, now: now, calendar: calendar) == nil)
        let reply = Data(#"{"action":"read","operation":"count","subject":"dirty","period":"today"}"#.utf8)
        let bowelPlan = try #require(ChatReadPlan.decodeTool(reply, now: now, calendar: calendar))
        thread.messages = [
            AIChatMessage(text: feeding, delivery: .sent, isLocalOnly: true, localReadPlan: feedPlan),
            AIChatMessage(role: .assistant, text: "Feeding", delivery: .sent, isLocalOnly: true),
            AIChatMessage(text: bowel, delivery: .sent, isLocalOnly: true, localReadPlan: bowelPlan),
            AIChatMessage(role: .assistant, text: "Bowel movements", delivery: .sent, isLocalOnly: true)
        ]
        _ = history.update(thread)
        try files.save(history)

        let relaunched = try AIChatHistoryFiles(directory: directory).load(for: id)
        let (resumed, prompt) = relaunched.active.addingDraft("昨天呢")
        let previous = try #require(resumed.localReadContext(before: prompt))
        let follow = try #require(ChatReadPlan.followUp("昨天呢", previous: previous, now: now, calendar: calendar))
        #expect(follow.subject == .dirty)
        let output = try ChatLocalRead.answer(follow, baby: baby, in: context, language: .zh, now: now, calendar: calendar)
        #expect(output.contains("共 2 条记录"))
        let wrong = try #require(ChatReadPlan.followUp("昨天呢", previous: feedPlan, now: now, calendar: calendar))
        let wrongOutput = try ChatLocalRead.answer(wrong, baby: baby, in: context, language: .zh, now: now, calendar: calendar)
        #expect(wrongOutput.contains("共 1 条记录"))

        // Missing read metadata should not cause an older topic to win.
        var legacy = resumed
        legacy.messages[2].localReadPlan = nil
        #expect(legacy.localReadContext(before: prompt) == nil)
        let noMetadata = try JSONEncoder().encode(legacy)
        let reopenedLegacy = try JSONDecoder().decode(AIChatThread.self, from: noMetadata)
        #expect(reopenedLegacy.messages[2].text == bowel)
        #expect(reopenedLegacy.localReadContext(before: prompt) == nil)
    }

    @Test func nonexistentClockTimeDoesNotNormalizeToAnotherHour() throws {
        var local = Calendar(identifier: .gregorian)
        local.timeZone = try #require(TimeZone(identifier: "America/Los_Angeles"))
        let springDay = TestSupport.utc(2026, 3, 8, 18)
        #expect(ChatReadPlan.parse("今天02:30到04:00喂奶几次", now: springDay, calendar: local) == nil)
    }

    @Test func localReadAndFollowUpUseOnlyCurrentBabyAndLocalCalendar() throws {
        let (_, context) = TestSupport.makeContext()
        let a = Baby.create(name: "Fixture", birthDate: TestSupport.utc(2025, 1, 1), in: context)
        let b = Baby.create(name: "Fixture", birthDate: TestSupport.utc(2025, 1, 1), in: context)
        let one = LogEvent.create(kind: .bottle, for: a, start: TestSupport.utc(2026,6,8,5), in: context)
        one.amountML = 120; one.bottleContent = .formula; one.notes = "Red cup"
        let previous = LogEvent.create(kind: .bottle, for: a, start: TestSupport.utc(2026,6,7,23), in: context)
        previous.amountML = 90; previous.bottleContent = .breastMilk
        let other = LogEvent.create(kind: .bottle, for: b, start: TestSupport.utc(2026,6,8,6), in: context)
        other.amountML = 300; other.notes = "private sibling text"
        let future = LogEvent.create(kind: .bottle, for: a, start: TestSupport.utc(2026,6,9), in: context)
        future.amountML = 800
        try context.save()
        let defaults = try #require(UserDefaults(suiteName: UUID().uuidString))
        let plan = try #require(ChatReadPlan.parse("今天一共喝了多少奶？", now: now, calendar: calendar))
        #expect(plan.operation == .total)
        func answer(_ plan: ChatReadPlan) throws -> String {
            try ChatLocalRead.answer(plan, baby: a, in: context, language: .zh, now: now, calendar: calendar, defaults: defaults)
        }
        let today = try answer(plan)
        #expect(today.contains("120 ml"))
        let follow = try #require(ChatReadPlan.followUp("那昨天呢？", previous: plan, now: now, calendar: calendar))
        #expect(try answer(follow).contains("90 ml"))
        let list = try #require(ChatReadPlan.parse("查看喂奶记录"))
        let text = try answer(list)
        #expect(!text.contains("private sibling") && !text.contains("300 ml") && !text.contains("800 ml"))
        let search = try #require(ChatReadPlan.parse("搜索记录“red cup”", now: now, calendar: calendar))
        #expect(try answer(search).contains("120 ml"))
        let sibling = try #require(ChatReadPlan.parse("搜索记录“private sibling”", now: now, calendar: calendar))
        #expect(try answer(sibling).contains("还没有记录"))
        #expect(!context.hasChanges)
    }

    @Test func clippedOvernightSleepGrowthAndNoFabricatedNursingVolume() throws {
        let (_, context) = TestSupport.makeContext()
        let baby = Baby.create(name: "A", birthDate: TestSupport.utc(2025,1,1), in: context)
        let slept = LogEvent.create(kind: .sleep, for: baby, start: TestSupport.utc(2026,6,7,23), in: context)
        slept.endDate = TestSupport.utc(2026,6,8,2)
        let nursed = LogEvent.create(kind: .breastfeed, for: baby, start: TestSupport.utc(2026,6,8,1), in: context)
        nursed.leftSeconds = 600; nursed.endDate = TestSupport.utc(2026,6,8,2)
        let measured = LogEvent.create(kind: .growth, for: baby, start: TestSupport.utc(2026,6,6), in: context)
        measured.weightKg = 7
        let later = LogEvent.create(kind: .growth, for: baby, start: TestSupport.utc(2026,6,7), in: context)
        later.lengthCm = 80
        try context.save()
        let defaults = try #require(UserDefaults(suiteName: UUID().uuidString))
        func read(_ question: String) throws -> String {
            let plan = try #require(ChatReadPlan.parse(question, now: now, calendar: calendar))
            return try ChatLocalRead.answer(plan, baby: baby, in: context, language: .zh, now: now, calendar: calendar, defaults: defaults)
        }
        #expect(try read("今天睡了多久").contains("2小时"))
        #expect(try read("上次体重是多少").contains("7 kg"))
        let feed = try read("今天一共喝了多少奶")
        #expect(feed.contains("10分钟") && !feed.contains("ml"))
    }
}
