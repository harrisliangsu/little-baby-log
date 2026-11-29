import SwiftUI
import CoreData
import BabyLogKit

/// Shown separately from the amount field when useful history is unavailable.
struct FormulaFallbackHint: View {
    let baby: Baby
    let language: ResolvedLanguage
    @FetchRequest private var weights: FetchedResults<LogEvent>

    init(baby: Baby, language: ResolvedLanguage) {
        self.baby = baby
        self.language = language
        let request = LogEvent.requestAll(baby: baby, kinds: [.growth])
        if let existing = request.predicate {
            request.predicate = NSCompoundPredicate(andPredicateWithSubpredicates: [
                existing, NSPredicate(format: "weightKg > 0 AND startDate <= %@", Date.now as NSDate)
            ])
        }
        request.fetchLimit = 5
        _weights = FetchRequest(fetchRequest: request)
    }

    var body: some View {
        DisclosureGroup(language == .zh ? "历史不足 · 查看月龄和体重参考" : "Not enough history · Age and weight reference") {
            VStack(alignment: .leading, spacing: 8) {
                if let reference = reference {
                    Text(summary(reference))
                    if let daily = reference.dailyWeightReferenceML {
                        Text(language == .zh
                             ? "按最近体重估算：纯配方喂养的总量参考约 \(daily) mL/天，不是这一顿的量。"
                             : "For exclusively formula-fed babies, the latest weight gives a rough daily reference of \(daily) mL. This is not a per-feed amount.")
                    } else if reference.firstWeek {
                        Text(language == .zh
                             ? "美国儿科学会给出的出生第一周一般参考是约 30–60 mL/次；按宝宝实际情况调整。"
                             : "For the first week, the AAP describes roughly 30–60 mL per feed as general guidance. Individual needs vary.")
                    } else if (6..<12).contains(reference.ageMonths) {
                        Text(language == .zh
                             ? "这一阶段的总奶量一般参考约 600–800 mL/天，包含母乳和配方奶，不是单顿配方奶量。"
                             : "A general reference at this age is roughly 600–800 mL of milk per day, including breast milk and formula. This is not a per-feed formula amount.")
                        Link(language == .zh ? "北京积水潭医院喂养参考" : "Beijing Jishuitan Hospital guidance",
                             destination: URL(string: "https://www.beijing.gov.cn/fuwu/bmfw/jhsyfwzdzx/2025gjjtr/jtjkcs/202505/t20250509_4085604.html")!)
                    }
                }
                Text(language == .zh
                     ? "按实际喝下的量记录。混合喂养、早产或有特殊喂养需求时，不用这项估算替代医生建议。冲调比例只按奶粉罐标签。"
                     : "Log the amount actually consumed. This is not a plan for mixed feeding, preterm infants, or special feeding needs. Follow the formula label for mixing.")
                Link(language == .zh ? "美国儿科学会喂养参考" : "AAP formula-feeding guidance",
                     destination: URL(string: "https://www.healthychildren.org/English/ages-stages/baby/formula-feeding/Pages/amount-and-schedule-of-formula-feedings.aspx")!)
            }
            .font(.footnote)
            .foregroundStyle(.secondary)
        }
        .font(.footnote)
        .accessibilityIdentifier("formula-feeding-reference")
    }

    private var reference: FormulaFeedingReference? {
        let recent = weights.first { event in
            guard let date = event.startDate,
                  date >= Date.now.addingTimeInterval(-30 * 24 * 3600) else { return false }
            return event.weightKg.isFinite && (1...25).contains(event.weightKg)
        }?.weightKg
        var calendar = Calendar.current
        if let zoneID = baby.birthTimeZoneID, let zone = TimeZone(identifier: zoneID) {
            calendar.timeZone = zone
        }
        return FormulaFeedingReference(birth: baby.birthDate, latestWeightKg: recent, now: .now, calendar: calendar)
    }

    private func summary(_ value: FormulaFeedingReference) -> String {
        let age = language == .zh ? "\(value.ageMonths) 月龄" : "Age: \(value.ageMonths) months"
        guard let weight = value.weightKg else { return age }
        let amount = weight.formatted(.number.precision(.fractionLength(0...2)))
        return "\(age) · \(amount) kg"
    }
}
