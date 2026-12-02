import CoreData
import Foundation

/// Never sends results over the network. Only the already-selected, saved profile may be queried.
@MainActor public enum ChatLocalRead {
    private static let maxRows = 2500
    private static let listRows = 20

    public static func answer(_ plan: ChatReadPlan, baby: Baby, in context: NSManagedObjectContext,
                              language: ResolvedLanguage, now: Date = .now, calendar: Calendar = .current,
                              defaults: UserDefaults = .standard) throws -> String {
        let zh = language == .zh
        guard baby.managedObjectContext === context, !baby.isDeleted, !baby.objectID.isTemporaryID, let id = baby.uuid else {
            throw IsolatedWriteError.recordUnavailable
        }
        let date = DateFormatter()
        date.locale = Locale(identifier: zh ? "zh_CN" : "en_US")
        date.calendar = calendar; date.timeZone = calendar.timeZone; date.dateFormat = "yyyy-MM-dd"
        let name = String(baby.displayName.prefix(80))
        if plan.operation == .profile {
            var parts = [name]
            if let birth = baby.birthDate {
                parts.append((zh ? "生日：" : "Born: ") + date.string(from: birth))
                let age = calendar.dateComponents([.year,.month,.day], from: calendar.startOfDay(for: birth), to: calendar.startOfDay(for: now))
                if birth <= now {
                    if zh {
                        parts.append("\(age.year ?? 0)岁\(age.month ?? 0)个月\(age.day ?? 0)天")
                    } else { parts.append(BabyAge.description(birthDate: birth, now: now, calendar: calendar)) }
                }
            }
            if let sex = baby.genderRaw {
                switch sex {
                case "male": parts.append(zh ? "男" : "Male")
                case "female": parts.append(zh ? "女" : "Female")
                default: break
                }
            }
            return parts.joined(separator: " · ")
        }
        if plan.operation == .reminders {
            return name + "\n" + reminders(ReminderSettingsStore(defaults: defaults).settings(for: id), language)
        }

        let request = LogEvent.requestAll(baby: baby, kinds: plan.subject.kinds)
        var predicates: [NSPredicate] = [request.predicate!, NSPredicate(format: "startDate <= %@", now as NSDate)]
        let summarizing = [.total, .summary, .trend].contains(plan.operation)
        if let interval = plan.interval {
            predicates.append(NSPredicate(format: "startDate < %@", interval.end as NSDate))
            if summarizing && plan.subject.kinds.contains(.sleep) {
                predicates.append(NSPredicate(format: "startDate >= %@ OR (kindRaw == %@ AND (endDate == nil OR endDate > %@))",
                                              interval.start as NSDate, EventKind.sleep.rawValue, interval.start as NSDate))
            } else { predicates.append(NSPredicate(format: "startDate >= %@", interval.start as NSDate)) }
        }
        switch plan.subject {
        // Legacy bottle rows without a content tag are treated as formula by record editing.
        case .formula: predicates.append(NSPredicate(format: "bottleContentRaw == %@ OR bottleContentRaw == nil", BottleContent.formula.rawValue))
        case .breastMilkBottle: predicates.append(NSPredicate(format: "bottleContentRaw == %@", BottleContent.breastMilk.rawValue))
        case .weight: predicates.append(NSPredicate(format: "weightKg > 0"))
        case .length: predicates.append(NSPredicate(format: "lengthCm > 0"))
        case .head: predicates.append(NSPredicate(format: "headCm > 0"))
        case .wet: predicates.append(NSPredicate(format: "diaperKindRaw IN %@", [DiaperKind.wet.rawValue, DiaperKind.mixed.rawValue]))
        case .dirty: predicates.append(NSPredicate(format: "diaperKindRaw IN %@", [DiaperKind.dirty.rawValue, DiaperKind.mixed.rawValue]))
        case .diaperChange: predicates.append(NSPredicate(format: "diaperKindRaw == %@", DiaperKind.dry.rawValue))
        case .kind(.diaper): predicates.append(NSPredicate(format: "externalID == nil OR NOT (externalID BEGINSWITH %@)", WetDiaperLink.prefix))
        default: break
        }
        request.predicate = NSCompoundPredicate(andPredicateWithSubpredicates: predicates)
        var periodLabel = zh ? "全部日期" : "All dates"
        if let period = plan.interval {
            let a = date.string(from: period.start)
            let b = date.string(from: period.end.addingTimeInterval(-1))
            if period.start != calendar.startOfDay(for: period.start) || period.end != calendar.startOfDay(for: period.end) {
                date.dateFormat = "yyyy-MM-dd HH:mm"
                periodLabel = date.string(from: period.start) + " – " + date.string(from: period.end)
                date.dateFormat = "yyyy-MM-dd"
            } else {
                periodLabel = a == b ? a : a + " – " + b
            }
        }
        let label = subjectLabel(plan.subject, language)
        let header = [name, periodLabel, label].joined(separator: " · ")
        if plan.operation == .count {
            let count = try context.count(for: request)
            return header + "\n" + (zh ? "共 \(count) 条记录" : "\(count) records")
        }
        request.fetchBatchSize = 100
        request.fetchLimit = plan.operation == .latest ? 1 : (plan.operation == .list ? listRows + 1 : maxRows + 1)
        var events = try context.fetch(request)
        if summarizing || plan.operation == .nextVaccine || plan.operation == .search, events.count > maxRows {
            return header + "\n" + (zh ? "记录超过单次查询上限，请缩短日期范围；未计算部分合计。" : "Too many records for one query. Narrow the dates; no partial total was calculated.")
        }
        let describer = EventDescriber(volumeUnit: defaults.string(forKey: "volumeUnit").flatMap(VolumeUnit.init(rawValue:)) ?? .milliliters,
                                       unitSystem: defaults.string(forKey: "unitSystem").flatMap(UnitSystem.init(rawValue:)) ?? .metric,
                                       locale: date.locale)
        if let search = plan.searchText {
            // Search visible fields only, never raw JSON, identifiers or the sibling profile.
            events = events.filter { event in
                [event.notes ?? "", event.activityName, event.foodName ?? "", event.medicineName ?? "", event.dose ?? "",
                 describer.summary(for: event, now: now, language: language)]
                    .contains { $0.range(of: search, options: [.caseInsensitive, .diacriticInsensitive]) != nil }
            }
        }
        if plan.operation == .nextVaccine {
            let planned = VaccineRecordOptions.doses(cityName: defaults.string(forKey: "vaccine.panel.city") ?? "",
                                                     outsideChina: defaults.bool(forKey: "vaccine.panel.outsideChina"),
                                                     birthDate: baby.birthDate, recordedIDs: Set(events.compactMap(\.vaccineDoseID)), today: now)
            guard let next = planned.first else {
                return name + "\n" + (zh ? "当前参考表没有可显示的下一剂。" : "No next dose is available in the current reference schedule.")
            }
            let title = next.entry.name(in: describer.locale)
            return name + "\n" + (zh ? "参考表中下一条未关联的剂次：\(title) 第 \(next.doseNumber) 剂，参考日期 \(date.string(from: next.referenceDate))。未关联不等于未接种。"
                                 : "Next unlinked reference dose: \(title), dose \(next.doseNumber), reference date \(date.string(from: next.referenceDate)). An unlinked dose does not establish it was missed.")
        }
        guard !events.isEmpty else { return header + "\n" + Copy.noRecords(language) }
        if [.latest, .list, .search].contains(plan.operation) {
            date.dateFormat = "yyyy-MM-dd HH:mm"
            var lines: [String] = [header]
            for event in events.prefix(listRows) {
                guard let start = event.startDate else { continue }
                let detail: String
                if event.kind == .temperature, event.temperatureC > 0, defaults.string(forKey: "recordTemperatureUnit") == "fahrenheit" {
                    detail = String(format: "%.1f °F", event.temperatureC * 1.8 + 32)
                } else { detail = describer.summary(for: event, now: now, language: language) }
                let note = String((event.notes ?? "").prefix(200)).replacingOccurrences(of: "\n", with: " ")
                let age = plan.operation == .latest ? Copy.ago(start, now: now, language) : ""
                lines.append([date.string(from: start), age, UICopy.kind(event.kind, language), String(detail.prefix(200)), note]
                    .filter { !$0.isEmpty }.joined(separator: " · "))
            }
            if events.count > listRows { lines.append(zh ? "仅列出最近 \(listRows) 条；可指定日期继续查询。" : "Showing the latest \(listRows). Select dates to see more.") }
            return lines.joined(separator: "\n")
        }
        let range = plan.interval ?? DateInterval(start: events.compactMap(\.startDate).min() ?? now,
                                                  end: now.addingTimeInterval(1))
        if plan.operation == .trend {
            var day = range.start
            var rows: [String] = [header]
            while day < range.end && rows.count <= 31 {
                guard let next = calendar.date(byAdding: .day, value: 1, to: day), next > day else { break }
                let interval = DateInterval(start: day, end: min(next, range.end))
                let summary = aggregate(events, interval, plan.subject, now, language, describer)
                rows.append(date.string(from: day) + "  " + (summary.isEmpty ? Copy.noRecords(language) : summary))
                day = next
            }
            return rows.joined(separator: "\n")
        }
        let summary = aggregate(events, range, plan.subject, now, language, describer)
        return header + "\n" + (summary.isEmpty ? Copy.noRecords(language) : summary)
    }

    private static func subjectLabel(_ subject: ChatReadPlan.Subject, _ language: ResolvedLanguage) -> String {
        switch subject {
        case .all: return language == .zh ? "全部记录" : "All records"
        case .feeds: return language == .zh ? "喂奶" : "Feeds"
        case .formula: return Copy.card(.formula, language)
        case .breastMilkBottle: return Copy.card(.breastBottle, language)
        case .weight: return language == .zh ? "体重" : "Weight"
        case .length: return language == .zh ? "身长" : "Length"
        case .head: return language == .zh ? "头围" : "Head circumference"
        case .wet: return Copy.card(.wet, language)
        case .dirty: return Copy.card(.dirty, language)
        case .diaperChange: return Copy.card(.diaperChange, language)
        case .kind(let kind): return UICopy.kind(kind, language)
        }
    }

    /// Counts start dates, but sleep duration is clipped to each local calendar interval exactly as
    /// in the daily recap. Nursing is a duration; never estimate nursing volume or sum medications.
    private static func aggregate(_ records: [LogEvent], _ interval: DateInterval, _ subject: ChatReadPlan.Subject,
                                  _ now: Date, _ language: ResolvedLanguage, _ describer: EventDescriber) -> String {
        let zh = language == .zh
        let rows = records.filter { ($0.startDate ?? .distantPast) >= interval.start && ($0.startDate ?? .distantFuture) < interval.end }
        let s = DaySummary(events: records, interval: interval, now: now)
        var pieces: [String] = []
        func volume(_ value: Double) -> String { describer.volumeUnit.format(milliliters: value, locale: describer.locale) }
        for kind in subject.kinds {
            let items = rows.filter { $0.kind == kind }
            if kind == .sleep && s.sleep > 0 {
                pieces.append(UICopy.kind(kind,language) + " " + Copy.duration(s.sleep,language)); continue
            }
            guard !items.isEmpty else { continue }
            let value: String
            switch kind {
            case .bottle: value = volume(s.bottleML)
            case .breastfeed: value = Copy.duration(s.nursing, language)
            case .pump: value = volume(s.pumpML)
            case .water: value = volume(items.reduce(0) { $0 + $1.amountML })
            case .diaper:
                let n = subject == .all || subject == .kind(.diaper) ? s.diaperCount : items.count
                if n > 0 { pieces.append(subjectLabel(subject == .all ? .kind(.diaper) : subject, language) + " " + Copy.count(n,language)) }
                continue
            case .growth, .temperature:
                let detail = describer.summary(for: items[0], now: now, language: language)
                value = detail.isEmpty ? "" : ((zh ? "最近 " : "latest ") + detail)
            default: value = ""
            }
            pieces.append([UICopy.kind(kind, language), Copy.count(items.count, language), value].filter { !$0.isEmpty }.joined(separator: " "))
        }
        return pieces.joined(separator: zh ? "；" : "; ")
    }

    private static func reminders(_ saved: BabyReminderSettings, _ language: ResolvedLanguage) -> String {
        let zh = language == .zh
        let settings = saved.adoptingRules()
        var lines = settings.rules.prefix(listRows).map { rule -> String in
            let time: String
            switch rule.trigger {
            case .fixedTime(let minutes): time = String(format: "%02d:%02d", max(0,min(minutes,1439)) / 60, max(0,min(minutes,1439)) % 60)
            case .intervalSinceLast(let minutes, _), .delayAfterEvent(let minutes, _):
                time = zh ? "间隔 \(minutes) 分钟" : "\(minutes) min interval"
            }
            let label = rule.title.isEmpty ? rule.reminderText : rule.title
            return [String(label.prefix(100)), time, rule.isEnabled ? Copy.on(language) : Copy.off(language)].joined(separator: " · ")
        }
        if settings.rules.count > listRows { lines.append(zh ? "仅列出前 \(listRows) 个。" : "Showing the first \(listRows).") }
        if settings.napWindow.isEnabled {
            lines.append(zh ? "小睡提醒：提前 \(settings.napWindow.leadMinutes) 分钟" : "Nap reminder: \(settings.napWindow.leadMinutes) min before")
        }
        return lines.isEmpty ? (zh ? "此设备没有已配置的提醒。" : "No reminders configured on this device.") : lines.joined(separator: "\n")
    }
}
