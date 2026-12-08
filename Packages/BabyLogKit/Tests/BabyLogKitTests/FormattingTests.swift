import Testing
import Foundation
@testable import BabyLogKit

struct DurationFormatTests {
    @Test func shortFormat() {
        #expect(DurationFormat.short(3900) == "1h 5m")
        #expect(DurationFormat.short(7200) == "2h")
        #expect(DurationFormat.short(720) == "12m")
        #expect(DurationFormat.short(45) == "<1m")
        #expect(DurationFormat.short(0) == "0m")
        #expect(DurationFormat.short(-30) == "0m")
        #expect(DurationFormat.short(3599) == "59m")
    }

    @Test func compactFormat() {
        #expect(DurationFormat.compact(0) == "0s")
        #expect(DurationFormat.compact(-3) == "0s")
        #expect(DurationFormat.compact(0.4) == "1s")
        #expect(DurationFormat.compact(45) == "45s")
        #expect(DurationFormat.compact(59.9) == "59s")
        #expect(DurationFormat.compact(60) == "1m")
        #expect(DurationFormat.compact(70) == "1m 10s")
        #expect(DurationFormat.compact(599) == "9m 59s")
        #expect(DurationFormat.compact(600) == "10m")
        #expect(DurationFormat.compact(725) == "12m")
        #expect(DurationFormat.compact(3900) == "1h 5m")
    }

    @Test func clockFormat() {
        #expect(DurationFormat.clock(309) == "5:09")
        #expect(DurationFormat.clock(3909) == "1:05:09")
        #expect(DurationFormat.clock(0) == "0:00")
        #expect(DurationFormat.clock(-5) == "0:00")
    }

    @Test func nonFiniteAndExtremeIntervalsNeverTrap() {
        for bad in [Double.nan, Double.infinity, -Double.infinity] {
            #expect(DurationFormat.short(bad) == "0m")
            #expect(DurationFormat.compact(bad) == "0s")
            #expect(DurationFormat.clock(bad) == "0:00")
            #expect(Copy.duration(bad, .en) == "0 min")
            #expect(Copy.duration(bad, .zh) == "0分钟")
        }
        #expect(!DurationFormat.short(1e20).isEmpty)
        #expect(!DurationFormat.compact(1e20).isEmpty)
        #expect(!DurationFormat.clock(1e20).isEmpty)
        #expect(!Copy.duration(1e20, .en).isEmpty)
        #expect(!Copy.ago(.distantPast, now: .distantFuture, .en).isEmpty)
        #expect(!Copy.widgetAgo(.distantPast, now: .distantFuture, .zh).isEmpty)
    }

    @Test func copyDurationOmitsZeroMinutesOnWholeHours() {
        #expect(Copy.duration(3600, .zh) == "1小时")
        #expect(Copy.duration(7200, .en) == "2h")
        #expect(Copy.duration(5400, .zh) == "1小时30分")
        #expect(Copy.duration(5400, .en) == "1h 30m")
        #expect(Copy.duration(1800, .zh) == "30分钟")
        #expect(Copy.duration(1800, .en) == "30 min")
    }

    @Test func validationTranslatesNursingDurationAndGenericAmount() {
        #expect(UICopy.validation("Enter a valid nursing duration.", .zh) == "请输入有效的亲喂时长。")
        #expect(UICopy.validation("Enter a valid nursing duration.", .en) == "Enter a valid nursing duration.")
        #expect(UICopy.validation("Enter the amount.", .zh) == "请填写数量。")
        #expect(UICopy.validation("Enter a valid solids amount.", .zh) == "请输入有效的勺数或水量。")
    }

    @Test func bilingualAIAndImportCopy() {
        #expect(AIProviderID.kimiAI.displayName(chinese: true) == "Kimi 国际")
        #expect(AIProviderID.kimiAI.displayName(chinese: false) == "Kimi Global")
        #expect(AIProviderID.kimiCN.displayName(chinese: false) == "Kimi China")
        let highspeed = AIModelCatalog.choices(for: .kimiAI).first { $0.rawID == "kimi-k3.1-pro-highspeed" }
        #expect(highspeed?.title(chinese: true) == "K3.1 Pro 高速")
        #expect(highspeed?.title(chinese: false) == "K3.1 Pro High-Speed")

        #expect(!ImportIntake.ordinaryFormats(.en).contains("普通"))
        #expect(!ImportIntake.assistedFormats(.en).contains("导入"))
        if case .rejected(let message) = ImportIntake.openOrdinary(data: Data(), filename: "empty.csv", language: .en) {
            #expect(message == "The file is empty.")
        } else {
            Issue.record("Expected empty file rejection")
        }
        let summaryPrompt = HistorySummaryText.userText(total: "2 times", facts: [SummaryFact(id: "1", line: "08:00 120 ml")], language: .en)
        #expect(summaryPrompt.contains("Total: 2 times"))
        #expect(!summaryPrompt.contains("合计"))
    }
}

struct BabyAgeTests {
    let cal = TestSupport.utcCalendar
    let now = TestSupport.utc(2026, 6, 15, 14, 30)

    func age(_ birth: Date) -> String {
        BabyAge.description(birthDate: birth, now: now, calendar: cal)
    }

    @Test func newborn() {
        #expect(age(TestSupport.utc(2026, 6, 15, 3)) == "Born today")
        #expect(age(TestSupport.utc(2026, 6, 14, 23)) == "1 day old")
        #expect(age(TestSupport.utc(2026, 6, 10)) == "5 days old")
    }

    @Test func weeks() {
        #expect(age(TestSupport.utc(2026, 6, 8)) == "1 week")
        #expect(age(TestSupport.utc(2026, 5, 23)) == "3 weeks, 2 days")
    }

    @Test func months() {
        #expect(age(TestSupport.utc(2026, 2, 8)) == "4 months, 1 week")
        #expect(age(TestSupport.utc(2026, 3, 15)) == "3 months")
    }

    @Test func years() {
        #expect(age(TestSupport.utc(2024, 3, 10)) == "2 years, 3 months")
        #expect(age(TestSupport.utc(2025, 6, 15)) == "1 year")
    }

    @Test func dueDate() {
        #expect(age(TestSupport.utc(2026, 6, 18)) == "Due in 3 days")
        #expect(age(TestSupport.utc(2026, 6, 16)) == "Due in 1 day")
    }
}

@MainActor
struct EventDescriberTests {
    let describer = EventDescriber(volumeUnit: .milliliters, unitSystem: .metric, locale: TestSupport.enUS)
    let now = TestSupport.utc(2026, 3, 10, 12)

    @Test func summaries() {
        let (_, ctx) = TestSupport.makeContext()
        let baby = Baby.create(name: "Ada", birthDate: now, in: ctx)

        let sleep = LogEvent.create(kind: .sleep, for: baby, start: now.addingTimeInterval(-34 * 60), in: ctx)
        #expect(describer.summary(for: sleep, now: now) == "Asleep for 34m")
        sleep.endDate = now.addingTimeInterval(-34 * 60 + 80 * 60)
        #expect(describer.summary(for: sleep, now: now) == "1h 20m")

        let nurse = LogEvent.create(kind: .breastfeed, for: baby, start: now, in: ctx)
        nurse.leftSeconds = 480; nurse.rightSeconds = 360; nurse.endDate = now
        #expect(describer.summary(for: nurse, now: now) == "L 8m · R 6m")
        nurse.leftSeconds = 45; nurse.rightSeconds = 70
        #expect(describer.summary(for: nurse, now: now) == "L 45s · R 1m 10s")
        nurse.leftSeconds = 0; nurse.rightSeconds = 30
        #expect(describer.summary(for: nurse, now: now) == "R 30s")

        let bottle = LogEvent.create(kind: .bottle, for: baby, start: now, in: ctx)
        bottle.amountML = 120; bottle.bottleContent = .formula
        #expect(describer.summary(for: bottle, now: now) == "120 ml formula")
        let ozDescriber = EventDescriber(volumeUnit: .ounces, unitSystem: .imperial, locale: TestSupport.enUS)
        #expect(ozDescriber.summary(for: bottle, now: now) == "4.1 oz formula")

        let diaper = LogEvent.create(kind: .diaper, for: baby, start: now, in: ctx)
        diaper.diaperKind = .mixed
        #expect(describer.summary(for: diaper, now: now) == "Wet + dirty")

        let pump = LogEvent.create(kind: .pump, for: baby, start: now, in: ctx)
        pump.leftML = 60; pump.rightML = 50
        #expect(describer.summary(for: pump, now: now) == "L 60 ml · R 50 ml")

        let growth = LogEvent.create(kind: .growth, for: baby, start: now, in: ctx)
        growth.weightKg = 4.25; growth.lengthCm = 55; growth.headCm = 37
        #expect(describer.summary(for: growth, now: now) == "4.25 kg · 55 cm · head 37 cm")

        let med = LogEvent.create(kind: .medicine, for: baby, start: now, in: ctx)
        med.medicineName = "Tylenol"; med.dose = "2.5 ml"
        #expect(describer.summary(for: med, now: now) == "Tylenol · 2.5 ml")

        let solids = LogEvent.create(kind: .solids, for: baby, start: now, in: ctx)
        solids.foodName = "Avocado"
        #expect(describer.summary(for: solids, now: now) == "Avocado")

        let memo = LogEvent.create(kind: .memo, for: baby, start: now, in: ctx)
        memo.notes = "First smile"
        #expect(describer.summary(for: memo, now: now) == "First smile")

        let openPump = LogEvent.create(kind: .pump, for: baby, start: now.addingTimeInterval(-3600), in: ctx)
        openPump.endDate = nil
        #expect(openPump.duration(at: now) == 0)
    }
}
