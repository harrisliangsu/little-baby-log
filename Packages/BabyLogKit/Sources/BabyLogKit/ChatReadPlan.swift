import Foundation

/// A closed, local read capability, never a SQL/predicate string, baby identifier or write request.
public struct ChatReadPlan: Codable, Equatable, Sendable {
    public enum Operation: String, Codable, CaseIterable, Sendable { case list, search, latest, count, total, summary, trend, profile, reminders, nextVaccine }
    public enum Subject: Codable, Equatable, Sendable {
        case all, feeds, formula, breastMilkBottle, wet, dirty, diaperChange, weight, length, head, kind(EventKind)

        init?(key: String) {
            switch key {
            case "weight": self = .weight
            case "length": self = .length
            case "head": self = .head
            case "all": self = .all
            case "feeds": self = .feeds
            case "formula": self = .formula
            case "breastMilkBottle": self = .breastMilkBottle
            case "wet": self = .wet
            case "dirty": self = .dirty
            case "diaperChange": self = .diaperChange
            default: guard let kind = EventKind(rawValue: key) else { return nil }; self = .kind(kind)
            }
        }

        var kinds: [EventKind] {
            switch self {
            case .all: return EventKind.allCases
            case .weight, .length, .head: return [.growth]
            case .feeds: return [.bottle, .breastfeed]
            case .formula, .breastMilkBottle: return [.bottle]
            case .wet, .dirty, .diaperChange: return [.diaper]
            case .kind(let kind): return [kind]
            }
        }
    }

    public let operation: Operation
    public let subject: Subject
    /// Nil means all recorded history. Other ranges are local-calendar, half-open.
    public let interval: DateInterval?
    public let searchText: String?
    private init(_ operation: Operation, _ subject: Subject, _ interval: DateInterval?, searchText: String? = nil) {
        self.operation = operation; self.subject = subject; self.interval = interval; self.searchText = searchText
    }

    public static let modelInstructions = """
    For a request to read the current baby's saved data, do not guess facts or claim access. Return just one object:
    {"action":"read","operation":"count","subject":"feeds","period":"today"}.
    operation=list/latest/count/total/summary/trend/profile/reminders/nextVaccine. subject=all/feeds/formula/breastMilkBottle/wet/dirty/diaperChange/weight/length/head/sleep/breastfeed/bottle/solids/diaper/pump/growth/medicine/temperature/water/supplement/vaccine/memo/bath/outing/custom. period=today/yesterday/last7/last30/all or local YYYY-MM-DD or YYYY-MM-DD/YYYY-MM-DD (inclusive).
    For a literal name/notes/food/medicine match use operation=search and one extra string "contains" (1...80 characters). It returns matching entries, not an inferred dose or side effect.
    profile/reminders use all+all; nextVaccine uses vaccine+all. trend needs a range of no more than 31 days. No other fields, baby IDs, predicates or SQL. If multiple babies, filters, hours, calculations or criteria cannot be represented exactly, ask briefly for clarification rather than discard constraints. Never classify a request to add, change or delete a record as a read.
    """

    public static func decodeTool(_ data: Data, now: Date = .now, calendar: Calendar = .current) -> Self? {
        guard data.count <= 2048,
              let dict = (try? JSONSerialization.jsonObject(with: data)) as? [String: String],
              dict["action"] == "read", let op = Operation(rawValue: dict["operation"] ?? ""),
              let subject = Subject(key: dict["subject"] ?? ""), let period = dict["period"] else { return nil }
        var keys: Set<String> = ["action", "operation", "subject", "period"]
        if op == .search { keys.insert("contains") }
        guard Set(dict.keys) == keys, let base = make(op, subject, period, now, calendar) else { return nil }
        return op == .search ? searching(base, for: dict["contains"] ?? "") : base
    }

    private static func searching(_ base: Self, for literal: String) -> Self? {
        let term = literal.trimmingCharacters(in: .whitespacesAndNewlines)
        guard (1...80).contains(term.count), !term.unicodeScalars.contains(where: CharacterSet.controlCharacters.contains) else { return nil }
        return Self(.search, base.subject, base.interval, searchText: term)
    }

    private static func make(_ op: Operation, _ subject: Subject, _ period: String, _ now: Date, _ cal: Calendar) -> Self? {
        if op == .profile || op == .reminders { guard subject == .all, period == "all" else { return nil } }
        if op == .nextVaccine { guard subject == .kind(.vaccine), period == "all" else { return nil } }
        if period == "all" { return op == .trend ? nil : Self(op, subject, nil) }
        let today = cal.startOfDay(for: now)
        let begin: Date, end: Date
        switch period {
        case "today", "yesterday", "last7", "last30", "last2":
            let days = ["last7": 7, "last30": 30, "last2": 2][period] ?? 1
            let offset = period == "yesterday" ? -1 : 0
            guard let a = cal.date(byAdding: .day, value: offset + 1 - days, to: today),
                  let b = cal.date(byAdding: .day, value: offset + 1, to: today) else { return nil }
            begin = a; end = b
        default:
            let dates = period.components(separatedBy: "/")
            guard (1...2).contains(dates.count), let a = day(dates[0], cal),
                  let b = day(dates.last ?? "", cal), b >= a,
                  let e = cal.date(byAdding: .day, value: 1, to: b) else { return nil }
            begin = a; end = e
        }
        guard let span = cal.dateComponents([.day], from: begin, to: end).day,
              (1...(op == .trend ? 31 : 366)).contains(span) else { return nil }
        return Self(op, subject, DateInterval(start: begin, end: end))
    }

    private static func day(_ value: String, _ calendar: Calendar) -> Date? {
        guard value.range(of: #"^[0-9]{4}-[0-9]{2}-[0-9]{2}$"#, options: .regularExpression) != nil else { return nil }
        let n = value.split(separator: "-").compactMap { Int($0) }
        var greg = Calendar(identifier: .gregorian); greg.timeZone = calendar.timeZone
        guard n.count == 3, let d = greg.date(from: DateComponents(year: n[0], month: n[1], day: n[2])) else { return nil }
        let parts = greg.dateComponents([.year,.month,.day], from: d)
        return parts.year == n[0] && parts.month == n[1] && parts.day == n[2] ? d : nil
    }

    private static let periods: [(String,[String])] = [
        ("last7", ["最近7天","过去7天","近7天","近七天","近一周","最近一周","过去一周","last 7 days","past 7 days"]),
        ("last30", ["最近30天","过去30天","近30天","近一个月","最近一个月","last 30 days","past 30 days"]),
        ("yesterday", ["昨天","昨日","yesterday"]), ("today", ["今天","今日","today"]),
        ("all", ["有史以来","所有日期","全部历史","all time","ever"])
    ]

    private static func period(_ text: String) -> String? {
        if let r = text.range(of: #"[0-9]{4}-[0-9]{2}-[0-9]{2}(?:\s*(?:/|至|到|to)\s*[0-9]{4}-[0-9]{2}-[0-9]{2})?"#, options: .regularExpression) {
            return String(text[r]).replacingOccurrences(of: #"\s*(?:至|到|to|/)\s*"#, with: "/", options: .regularExpression)
        }
        return periods.first { $0.1.contains(where: text.contains) }?.0
    }

    public static func followUpPeriod(_ text: String) -> String? {
        var stripped = text.lowercased().trimmingCharacters(in: .whitespacesAndNewlines.union(.punctuationCharacters))
        for prefix in ["那","what about ", "how about ", "and "] where stripped.hasPrefix(prefix) { stripped.removeFirst(prefix.count); break }
        if stripped.hasSuffix("呢") { stripped.removeLast() }
        guard let p = period(stripped),
              periods.contains(where: { $0.1.contains(stripped) }) || stripped == p else { return nil }
        return p
    }

    public static func followUp(_ text: String, previous: Self, now: Date = .now, calendar: Calendar = .current) -> Self? {
        guard let p = followUpPeriod(text),
              let base = make(previous.operation, previous.subject, p, now, calendar) else { return nil }
        if let old = previous.interval,
           old.start != calendar.startOfDay(for: old.start) || old.end != calendar.startOfDay(for: old.end) {
            // “Yesterday?” keeps the previous clock filter rather than silently querying all day.
            guard let day = base.interval, calendar.isDate(day.start, inSameDayAs: day.end.addingTimeInterval(-1)),
                  calendar.isDate(old.start, inSameDayAs: old.end) else { return nil }
            let from = calendar.dateComponents([.hour, .minute], from: old.start)
            let to = calendar.dateComponents([.hour, .minute], from: old.end)
            guard let ah = from.hour, let am = from.minute, let bh = to.hour, let bm = to.minute,
                  let a = localTime(ah, am, on: day.start, calendar: calendar),
                  let b = localTime(bh, bm, on: day.start, calendar: calendar), a < b else { return nil }
            return Self(base.operation, base.subject, DateInterval(start: a, end: b), searchText: previous.searchText)
        }
        return previous.searchText.map { Self(.search, base.subject, base.interval, searchText: $0) } ?? base
    }

    /// Used both by the parser and the caller, so a day-only provider proposal cannot
    /// replace an exact clock-time constraint the local parser could not represent.
    public static func hasClockConstraint(_ input: String) -> Bool {
        let text = input.lowercased()
        if text.range(of: #"\d{1,2}\s*(?:点|時|小时|小時|时(?!间|候)|[:：]\d{2}|a\.?m\.?\b|p\.?m\.?\b|hours?\b)"#,
                      options: .regularExpression) != nil { return true }
        return ["上午","下午","凌晨","午夜","早上","早晨","晚上","中午","小时内","morning","afternoon","evening","noon","midnight"]
            .contains(where: text.contains)
    }

    /// The query plan does not carry numeric predicates. Never return an
    /// unfiltered result for a question that asks for a threshold.
    public static func hasNumericConstraint(_ input: String) -> Bool {
        let text = input.precomposedStringWithCompatibilityMapping.lowercased()
        return text.range(of: #"(?:(?:不低于|不低於|不少于|不少於|不超过|不超過|不高于|不高於|不多于|不多於|大于|大於|小于|小於|高于|高於|低于|低於|超过|超過|少于|少於|多于|多於|至少|至多|最多|最少|等于|等於|介于|介於|\b(?:over|under|above|below|more than|less than|greater than|at least|at most|equal to|between)\b|[<>≤≥=])\s*[0-9]|[0-9]+(?:[.,][0-9]+)?\s*(?:ml|毫升|oz|盎司|kg|千克|公斤|克|cm|厘米|°[cf]|度|分钟|小时)?\s*(?:以上|以下|以内|以內))"#,
                          options: .regularExpression) != nil
    }

    private static func clockRange(_ text: String, now: Date, calendar: Calendar) -> Self? {
        // A narrow exact same-day syntax, not a heuristic that can silently discard other ranges.
        let endpoint = #"([0-9]{1,2})(?:[:：]([0-9]{2})|点(?:([0-9]{1,2})分)?)"#
        let pattern = #"^(今天|今日|昨天|昨日|today|yesterday)\s*"#
            + endpoint + #"\s*(?:到|至|–|-|to)\s*"# + endpoint + #"\s*(.+)$"#
        guard let expression = try? NSRegularExpression(pattern: pattern),
              let match = expression.firstMatch(in: text, range: NSRange(text.startIndex..<text.endIndex, in: text)) else { return nil }
        let source = text as NSString
        func group(_ index: Int) -> String? {
            let range = match.range(at: index)
            return range.location == NSNotFound ? nil : source.substring(with: range)
        }
        guard let dayText = group(1), let first = group(2).flatMap(Int.init), let second = group(5).flatMap(Int.init),
              let remaining = group(8), period(remaining) == nil, !hasClockConstraint(remaining),
              let base = parse(remaining, now: now, calendar: calendar), [.list,.latest,.count,.total,.summary].contains(base.operation)
        else { return nil }
        let minute1 = group(3).flatMap(Int.init) ?? group(4).flatMap(Int.init) ?? 0
        let minute2 = group(6).flatMap(Int.init) ?? group(7).flatMap(Int.init) ?? 0
        let offset = ["昨天", "昨日", "yesterday"].contains(dayText) ? -1 : 0
        guard let startOfDay = calendar.date(byAdding: .day, value: offset, to: calendar.startOfDay(for: now)) else { return nil }
        guard let begin = localTime(first, minute1, on: startOfDay, calendar: calendar),
              let end = localTime(second, minute2, on: startOfDay, calendar: calendar), begin < end else { return nil }
        return Self(base.operation, base.subject, DateInterval(start: begin, end: end))
    }

    private static func localTime(_ hour: Int, _ minute: Int, on startOfDay: Date, calendar: Calendar) -> Date? {
        guard (0...23).contains(hour), (0...59).contains(minute) else { return nil }
        let components = DateComponents(hour: hour, minute: minute, second: 0)
        let anchor = startOfDay.addingTimeInterval(-1)
        guard let firstMatch = calendar.nextDate(after: anchor, matching: components, matchingPolicy: .strict,
                                                 repeatedTimePolicy: .first),
              calendar.isDate(firstMatch, inSameDayAs: startOfDay),
              firstMatch == calendar.nextDate(after: anchor, matching: components, matchingPolicy: .strict,
                                             repeatedTimePolicy: .last) else { return nil }
        return firstMatch
    }

    /// Deterministic shortcuts for common questions. Unrepresentable constraints must fall through
    /// rather than produce a plausible but incorrect answer for a different question.
    public static func parse(_ text: String, now: Date = .now, calendar: Calendar = .current) -> Self? {
        let s = text.lowercased().trimmingCharacters(in: .whitespacesAndNewlines)
        guard !s.isEmpty, s.count <= 360 else { return nil }
        func has(_ terms: [String]) -> Bool { terms.contains(where: s.contains) }
        // Positive commands frequently include “last”, a date or a quantity. Never consume
        // a write just because its object happens to sound like a query.
        if s.range(of: #"^(?:(?:麻烦|请|帮我|给我|帮忙|再|先|顺便|现在|补|补充)\s*)*(?:记录(?:上|刚|今天|昨天|前|一次|一下|一笔|一条|为|到|喂|吃|喝|体温|体重|奶粉|睡|大便|小便|宝宝|疫苗|用药|\s|[:：0-9])|记笔|记一|补记|写入|录入|存下|添加|新增|改成|改为)"#, options: .regularExpression) != nil
            || s.range(of: #"^(?:(?:please|can you|could you|would you)\s+)*(?:log|record|save|add|create|edit|change|update|remove|delete|clear|start|stop)\b"#, options: .regularExpression) != nil
            || has(["然后记录","并记录","并帮我","顺便记录","顺便记","并记下","并计时","然后记","and log ","and record "]) { return nil }
        guard !hasNumericConstraint(s) else { return nil }
        if hasClockConstraint(s) { return clockRange(s, now: now, calendar: calendar) }

        guard !has(["清空","删除","新增","添加","记一下","记下","帮我记","修改","更新","纠正","取消","关闭","打开","设置","创建","启用","停用","提醒我","给我提醒","不要","除了","不含","仅限","相比","比较","对比","是不是","是否正常","正常吗","建议","怎么办","用多少","应该","能不能","可以吗","怎么","为什么","所有宝宝","其他宝宝","另一个","上一周","上周","上月","上个月","本周","这周","本月","前天","早上","早晨","晚上","下午","上午","凌晨","小时内","以前","之后","之前","前后",
                    "delete", "remove", "clear", "add ", "create", "update", "edit ", "set ", "remind me", "should", "normal", "compare", " except", " other baby", "last week", "this week", "last month", "this month", "morning", "evening", "afternoon"]) else { return nil }
        let p = period(s)
        if periods.filter({ entry in entry.1.contains(where: s.contains) }).count > 1 { return nil }
        if has(["明天","后天","去年","今年","上次之后","每次平均","平均","最大","最小","最长","最短","最多","最少","minimum","maximum","average","longest","highest","lowest","before ","after "]) { return nil }
        // A count of unrecognized days, a Chinese-style date or hour cannot be replaced by "today".
        if s.range(of: #"(?:\d+\s*(?:天|days?|小时|hours?|点|年|月)|\d{1,2}:\d{2})"#, options: .regularExpression) != nil, p == nil { return nil }
        // Only an explicit literal is used for this local shortcut. Other wording can be
        // translated to the same typed search by a provider after message consent.
        if s.range(of: #"^(?:(?:搜索|查找)(?:记录)?|(?:search|find)(?: records)?)\s*(?:“[^”]+”|「[^」]+」|"[^"]+")$"#, options: .regularExpression) != nil,
           let match = s.range(of: #"(?<=“)[^”]+(?=”)|(?<=「)[^」]+(?=」)|(?<=")[^"]+(?=")"#, options: .regularExpression),
           let base = make(.search, .all, "all", now, calendar) {
            return searching(base, for: String(s[match]))
        }
        let read = has(["查查","最后一次","上回","什么","哪几","一共","总共","没喂奶","没喝奶","什么时候","总量","查询","查看","看看","查下","查一下","多少","几次","几条","几点","多久","多长","上次","上一次","最后一次","最近一次","有哪些","哪些","什么时候","什么时间","汇总","趋势","统计","历史","列表","明细","多大","几个月","多重","多高","多少度","what","show","list","query","how many","how much","when","how long","when was","latest","last feed","summary","trend","total","history","how old", "how heavy","how tall"])
        guard read else { return nil }
        if has(["资料","档案信息","生日","出生日期","多大","几个月大","性别","profile","birthday","how old","birth date"]) { return make(.profile,.all,"all",now,calendar) }
        if has(["提醒","闹钟","reminder","alarm"]) { return make(.reminders,.all,"all",now,calendar) }
        if has(["疫苗","vaccine"]), has(["下一","下次","未打","待打","next","upcoming"]) { return make(.nextVaccine,.kind(.vaccine),"all",now,calendar) }

        let options: [(Subject,[String])] = [
            (.breastMilkBottle,["母乳瓶喂","瓶喂母乳","expressed milk","breast milk bottle"]),
            (.formula,["奶粉","配方奶","formula"]), (.kind(.breastfeed), ["亲喂","哺乳","nursing","breastfeed"]),
            (.kind(.bottle), ["奶瓶","瓶喂","bottle"]), (.kind(.pump), ["吸奶","挤奶","泵奶","pump"]),
            (.wet, ["小便","尿尿","wet diaper","pee"]), (.dirty, ["大便","便便","stool","poop","dirty diaper"]),
            (.diaperChange, ["换尿布","换尿裤","换尿不湿","diaper change"]), (.kind(.diaper), ["尿布","尿不湿","diaper"]),
            (.kind(.sleep), ["睡","小盹","sleep","nap"]), (.kind(.solids), ["辅食","solids","solid food"]),
            (.weight, ["体重","多重","weight","how heavy"]), (.length, ["身高","身长","多高","height","length","how tall"]),
            (.head, ["头围","head circumference"]), (.kind(.growth), ["生长","growth"]),
            (.kind(.temperature), ["体温","温度","temperature"]), (.kind(.medicine), ["用药","药品","药物","吃药","药","medication","medicine"]),
            (.kind(.water), ["喝水","饮水","水量","多少水","water"]), (.kind(.supplement), ["补充剂","营养剂","营养补充","supplement"]),
            (.kind(.vaccine), ["疫苗","接种","vaccin"]), (.kind(.bath), ["洗澡","沐浴","bath"]),
            (.kind(.outing), ["外出","出门","outing"]), (.kind(.memo), ["备注","备忘","随记","memo","note"]),
            (.kind(.custom), ["自定义","custom"]), (.feeds,["喂奶","奶量","喝奶","吃奶","多少奶","feed","milk"])
        ]
        let matches = options.filter { has($0.1) }.map(\.0)
        let subject = matches.first ?? .all
        if matches.dropFirst().contains(where: { next in
            if next == .feeds && [.formula,.breastMilkBottle,.kind(.bottle),.kind(.breastfeed),.kind(.pump)].contains(subject) { return false }
            if next == .kind(.diaper) && [.wet,.dirty,.diaperChange].contains(subject) { return false }
            if next == .kind(.bottle) && subject == .breastMilkBottle { return false }
            return true
        }) { return nil }
        if subject == .all, !has(["记录","数据","汇总","总结","趋势","record","summary","trend","data"]) { return nil }
        let latest = has(["没喂奶","没喝奶","上回","上次","上一次","最近一次","最后一次","最新","latest","last feed","last sleep","last bottle","last diaper","last time","when was"])
        let op: Operation
        if latest { op = .latest }
        else if has(["趋势","trend"]) { op = .trend }
        else if has(["几次","几条","多少次","多少条","次数","how many","count"]) { op = .count }
        else if has(["汇总","总结","summary","overview"]) { op = .summary }
        else if ([.kind(.growth), .weight, .length, .head, .kind(.temperature)].contains(subject)) && has(["多少","多重","多高","how heavy","how tall","what is"]) { op = .latest }
        else if has(["多久","多长","奶量","水量","总计","总共","一共","多少奶","多少毫升","喝了多少","睡了多少","how long","total","how much"]) { op = .total }
        else { op = .list }
        let defaultPeriod: String
        if op == .trend { defaultPeriod = "last7" }
        else if [.latest, .list, .count].contains(op) || has(["全部", "历史", "所有", "all ", "history"]) { defaultPeriod = "all" }
        else { defaultPeriod = "today" }
        return make(op, subject, p ?? defaultPeriod, now, calendar)
    }
}
