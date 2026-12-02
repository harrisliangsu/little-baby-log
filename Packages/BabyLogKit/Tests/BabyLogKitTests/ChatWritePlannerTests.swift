import CoreData
import Foundation
import Testing
@testable import BabyLogKit

@MainActor
struct ChatWritePlannerTests {
    private let now = Date(timeIntervalSince1970: 1_700_000_000)

    private func response(_ fields: [String: Any]) throws -> Data {
        let inner = try JSONSerialization.data(withJSONObject: ["write":fields])
        return try JSONSerialization.data(withJSONObject: ["choices":[["message":["content":String(decoding: inner, as: UTF8.self)]]]])
    }

    @Test func allNineteenCategoriesCanOpenAndModelCannotExecute() throws {
        let localNames = ["亲喂","奶粉","小便","大便","换尿布","睡眠","瓶喂母乳","辅食","吸奶","生长","用药","体温","喝水","补充剂","疫苗","随记","洗澡","外出","自定义"]
        #expect(localNames.count == HomeCard.allCases.count)
        for (card, label) in zip(HomeCard.allCases, localNames) {
            guard case .review(let local) = ChatWritePlanner.local("记录" + label, now: now),
                  case .review(let model) = ChatWritePlanner.model(response: try response(["baby":"Current","card":card.rawValue]), now: now) else {
                Issue.record("Missing editable route for \(card)")
                continue
            }
            #expect(local.kind == card.eventKind)
            #expect(model.kind == card.eventKind)
            if card == .breastBottle { #expect(model.bottleContent == .breastMilk) }
        }
        for destination in ChatWriteDestination.allCases {
            let card = ChatWritePlanner.model(response: try response(["open":destination.rawValue]), now: now)
            #expect(card == .open(destination))
        }
        let invalid: [[String: Any]] = [
            ["baby":"Baby2","card":"water","amountML":80], ["card":"water","amountML":80],
            ["baby":"Current","card":"water","amountML":80,"direct":true],
            ["baby":"Current","card":"water","amountML":true], ["baby":"Current","card":"medicine","weightKg":22],
            ["open":"clearRecords","execute":true], ["open":"arbitraryURL"]
        ]
        for fields in invalid {
            let invalidResult = ChatWritePlanner.model(response: try response(fields), now: now)
            #expect(invalidResult == .clarify)
        }
    }

    @Test func readsNegationsMixedIntentsAndUnstatedUnitsNeverAutoWrite() {
        for sentence in ["直接记录奶粉 90ml？","直接记录水70ml 吗","今天喝了多少水","请不要直接记录奶粉90ml",
                         "她说直接记录奶粉90ml","如果喝了就直接记录水80ml","直接记录哥哥奶粉90ml",
                         "直接记录水80ml 和昨天的体温","直接记录水80ml，备注：吐了","直接记录昨天喝水80ml",
                         "直接记录奶粉90","How do I directly log water 80ml?", "do not directly log water 80ml",
                         "直接记录药品 5ml","直接记录水0ml","直接记录水2001ml","直接记录母乳90ml",
                         "清空所有记录", "删除记录", "记录水80毫升", "directly log water -80ml"] {
            if case .direct = ChatWritePlanner.local(sentence, now: now) { Issue.record("Unexpected insert for \(sentence)") }
        }
        guard case .direct(let milk) = ChatWritePlanner.local("直接记录瓶喂母乳 3oz", now: now),
              case .review(let water) = ChatWritePlanner.local("记录饮水80毫升", now: now) else {
            Issue.record("Expected complete bottle and water intents"); return
        }
        #expect(milk.bottleContent == .breastMilk)
        #expect(milk.amountML == VolumeUnit.ounces.milliliters(from: 3))
        #expect(milk.startDate == now)
        #expect(water.amountML == 80)
    }

    @Test func careDetailsStayDraftsWithExplicitUnitsAndTimes() throws {
        guard case .review(let stool) = ChatWritePlanner.model(response: try response(
            ["baby":"Current","card":"dirty","diaper":"mixed","stool":["amount":"small","texture":"soft","shade":"green"]]
        ), now: now), case .review(let food) = ChatWritePlanner.model(response: try response(
            ["baby":"Current","card":"solids","foods":[["name":"南瓜","spoons":2],["name":"胡萝卜","spoons":1]],"waterML":15]
        ), now: now), case .review(let sleep) = ChatWritePlanner.model(response: try response(
            ["baby":"Current","card":"sleep","minutesAgo":50,"durationMinutes":25]
        ), now: now), case .review(let vaccine) = ChatWritePlanner.model(response: try response(
            ["baby":"Current","card":"vaccine","name":"手工记录 第二剂"]
        ), now: now) else { Issue.record("Could not build care review"); return }
        #expect(stool.diaperKind == .mixed)
        #expect(stool.stoolDetail == StoolDetail(amount: .small, texture: .soft, shade: .green))
        #expect(food.solids.namesSummary == "南瓜、胡萝卜")
        #expect(food.solids.items.first?.spoons == 2 && food.solids.waterML == 15)
        #expect(sleep.startDate == now.addingTimeInterval(-3000))
        #expect(sleep.endDate == now.addingTimeInterval(-1500))
        #expect(vaccine.activityName == "手工记录 第二剂" && vaccine.vaccineDoseID == nil)
        let malformed = ChatWritePlanner.model(response: try response(["baby":"Current","card":"sleep","start":"not a date"]), now: now)
        #expect(malformed == .clarify)
        guard case .review(let unknownDuration) = ChatWritePlanner.model(response: try response(["baby":"Current","card":"sleep"]), now: now) else {
            Issue.record("Missing values should open review"); return
        }
        #expect(unknownDuration.startDate == unknownDuration.endDate)
        #expect(unknownDuration.validationMessage != nil)
    }

    @Test func directWriteIsBoundToBabyAndIdempotentAcrossRetries() throws {
        let (_, context) = TestSupport.makeContext()
        let baby = Baby.create(name: "同名", birthDate: now, in: context)
        let sibling = Baby.create(name: "同名", birthDate: now, in: context)
        try context.save()
        let babyID = try #require(baby.uuid), siblingID = try #require(sibling.uuid)
        let message = UUID()
        let plan = try #require(ChatWritePlanner.local("直接记录刚刚奶粉120ml", now: now))
        let wrote = try ChatWriteCommit.record(plan, babyID: babyID, requestID: message, in: context)
        let twice = try ChatWriteCommit.record(plan, babyID: babyID, requestID: message, in: context)
        #expect(wrote && !twice)
        do {
            _ = try ChatWriteCommit.record(plan, babyID: siblingID, requestID: message, in: context)
            Issue.record("A stale message must not write to a sibling")
        } catch ChatWriteCommit.Failure.profileUnavailable {}
        guard case .direct(let draft) = plan else { Issue.record("Expected a direct command"); return }
        do {
            _ = try ChatWriteCommit.record(.review(draft), babyID: babyID, requestID: UUID(), in: context)
            Issue.record("A model review must not write")
        } catch ChatWriteCommit.Failure.requiresReview {}
        let events = try context.fetch(LogEvent.fetchRequest())
        #expect(events.count == 1)
        #expect(events.first?.baby?.uuid == babyID)
        #expect(events.first?.amountML == 120)
    }
}
