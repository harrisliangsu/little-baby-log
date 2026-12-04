import Foundation

/// A local navigation proposal has no side effect. The destination owns its existing confirmations.
public enum ChatWriteDestination: String, CaseIterable, Sendable {
    case editRecord, deleteRecord, clearRecords, importRecords, reminders, profile, homeCards, settings, exportRecords, recordCatalog
}

public enum ChatWritePlan: Equatable {
    case review(EventDraft)
    case direct(EventDraft)
    case open(ChatWriteDestination)
    case clarify
}

public enum ChatWritePlanner {
    public static let modelInstructions = """
    If the caregiver asks to add one care record, return {"write":{"baby":"Current","card":"water","amountML":80}}.
    card: breast, formula, breastBottle (bottled expressed milk), wet, dirty, diaperChange, sleep, solids, pump, growth, medicine, temperature, water, supplement, vaccine, memo, bath, outing, custom. Never guess the baby, units, times, amounts, medical advice or schedule links. Only Current; ambiguous or another baby's record: ask a question via text. Do not claim anything has been saved.
    Optional explicitly stated fields: start/end (ISO8601 with offset), minutesAgo, durationMinutes, notes, amountML, leftMinutes/rightMinutes (nursing), leftML/rightML (pump), foods:[{name,spoons?}], waterML (solids), diaper:wet/dirty/mixed/dry, stool:{amount:small/medium/large,texture:hard/formed/soft/pasty/watery/foamy,shade:black/yellow/green/brown/red/white}, weightKg/lengthCm/headCm, medicineName/dose, temperatureC, name (e.g. vaccine including its stated dose). Omit missing fields. For multiple named acts, clarify or use separate legacy items only for supported types; never silently reduce them to one. An edit, delete, import, export, clear, profile, cards, reminder or settings request may only show a navigation card via {"write":{"open":"editRecord|deleteRecord|importRecords|exportRecords|clearRecords|profile|homeCards|reminders|settings|recordCatalog"}} (choose one). Never output direct execution; do not offer a write for a query or a negated instruction.
    """

    /// Only complete, anchored local commands can produce .direct. A stray number, past date,
    /// third-party name, question or extra clause cannot accidentally become a completed log.
    public static func local(_ text: String, now: Date = .now) -> ChatWritePlan? {
        let raw = text.trimmingCharacters(in: .whitespacesAndNewlines).lowercased()
        guard !raw.isEmpty, raw.utf8.count <= 2048,
              !raw.contains("?"), !raw.contains("？") else { return nil }
        let command = raw.trimmingCharacters(in: CharacterSet(charactersIn: "。.!！"))
            .trimmingCharacters(in: .whitespacesAndNewlines)
        if let m = capture(#"^(直接记录|直接记下|log directly\s+|directly log\s+)\s*(?:刚刚|刚才|现在|just now\s+)?\s*(奶粉|配方奶|瓶喂母乳|母乳瓶喂|喝水|饮水|水|formula|expressed milk|water)\s*([0-9]{1,4}(?:\.[0-9]{1,2})?)\s*(毫升|ml|盎司|oz)$"#, in: command),
           let value = Double(m[3]), let card = volumeCard(m[2]) {
            var draft = EventDraft(card: card, now: now)
            draft.amountML = unit(m[4]).milliliters(from: value)
            // Outside the app's existing bulk import limit, show the value for review; never cap it silently.
            guard value > 0, draft.amountML <= 2000, draft.validationMessage == nil else { return .review(draft) }
            return .direct(draft)
        }
        if let m = capture(#"^(?:记录|添加|记下|记一下|log\s+|record\s+|add\s+)\s*(?:刚刚|刚才|现在|just now\s+)?\s*(奶粉|配方奶|瓶喂母乳|母乳瓶喂|喝水|饮水|水|formula|expressed milk|water)\s*([0-9]{1,4}(?:\.[0-9]{1,2})?)\s*(毫升|ml|盎司|oz)$"#, in: command),
           let value = Double(m[2]), let card = volumeCard(m[1]) {
            var draft = EventDraft(card: card, now: now)
            draft.amountML = unit(m[3]).milliliters(from: value)
            return .review(draft)
        }
        // Exact shortcuts only; don't discard qualifying clauses (e.g. a time, amount or baby name).
        if let route = destinations.first(where: { $0.1.contains(command) }) { return .open(route.0) }
        if let card = blankCard(for: command) { return .review(EventDraft(card: card, now: now)) }
        return nil
    }

    /// Closed-form "open category" intents only, with NO caregiver-provided amounts/details.
    /// Present .card(card) for these to reuse the existing editor's shortcuts and defaults.
    public static func blankCard(for text: String) -> HomeCard? {
        let command = text.trimmingCharacters(in: .whitespacesAndNewlines).lowercased()
            .trimmingCharacters(in: CharacterSet(charactersIn: "。.!！"))
            .trimmingCharacters(in: .whitespacesAndNewlines)
        for prefix in ["请帮我记录", "帮我记录", "直接记录", "记录一下", "记录", "添加", "新增", "记一下", "打开", "record ", "log ", "add ", "open "] where command.hasPrefix(prefix) {
            let value = String(command.dropFirst(prefix.count)).trimmingCharacters(in: .whitespaces)
            if let item = names.first(where: { $0.1.contains(value) }) { return item.0 }
        }
        return nil
    }

    private static let names: [(HomeCard, [String])] = [
        (.breast, ["亲喂","哺乳","母乳亲喂","nursing","breastfeeding"]),
        (.formula, ["奶粉","配方奶","formula"]),
        (.breastBottle, ["瓶喂母乳","母乳瓶喂","expressed milk","bottled breast milk"]),
        (.wet, ["小便","尿尿","wet diaper"]), (.dirty, ["大便","便便","dirty diaper"]),
        (.diaperChange, ["换尿布","换尿片","换尿不湿","换纸尿裤","换尿裤","diaper change"]),
        (.sleep, ["睡眠","睡觉","sleep"]), (.solids, ["辅食","solids","solid food"]),
        (.pump, ["吸奶","泵奶","pump","pumping"]), (.growth, ["生长","身高","身长","体重","头围","growth","weight","height"]),
        (.medicine, ["用药","药品","药物","吃药","medicine","medication"]),
        (.temperature, ["体温","temperature"]), (.water, ["喝水","饮水","水","water"]),
        (.supplement, ["补充剂","营养补充","supplement"]), (.vaccine, ["疫苗","接种","疫苗接种","vaccine","vaccination"]),
        (.memo, ["备注","随记","便签","memo","note"]), (.bath, ["洗澡","沐浴","bath"]),
        (.outing, ["外出","出门","outing"]), (.custom, ["自定义","自定义记录","custom","custom record"])
    ]

    private static let destinations: [(ChatWriteDestination, [String])] = [
        (.editRecord, ["修改记录","编辑记录","更正记录","补改记录","edit record","edit a record","correct a record"]),
        (.deleteRecord, ["删除记录","删除一条记录","delete record","delete a record","remove a record"]),
        (.clearRecords, ["清空记录","清空数据","清空全部记录","清空所有记录","clear records","clear all records"]),
        (.importRecords, ["导入","导入记录","导入数据","增量导入","import data","import records"]),
        (.exportRecords, ["导出","导出数据","导出记录","export records","export data"]),
        (.reminders, ["设置提醒","添加提醒","修改提醒","删除提醒","提醒设置","新增闹钟","add reminder","set a reminder","manage reminders"]),
        (.profile, ["编辑宝宝资料","修改宝宝资料","编辑宝宝头像","宝宝资料","edit baby profile","edit profile"]),
        (.homeCards, ["编辑首页卡片","设置首页卡片","调整卡片顺序","首页卡片设置","manage home cards"]),
        (.settings, ["打开设置","修改设置","调整设置","open settings","change settings"]),
        (.recordCatalog, ["记录","添加记录","新增记录","其他记录","添加其他记录","add record","new record","log a record"])
    ]

    private static func volumeCard(_ name: String) -> HomeCard? {
        [.formula, .breastBottle, .water].first { card in
            names.first(where: { $0.0 == card })?.1.contains(name) == true
        }
    }

    private static func unit(_ name: String) -> VolumeUnit { ["oz","盎司"].contains(name) ? .ounces : .milliliters }

    private static func capture(_ pattern: String, in text: String) -> [String]? {
        guard let regex = try? NSRegularExpression(pattern: pattern),
              let match = regex.firstMatch(in: text, range: NSRange(text.startIndex..<text.endIndex, in: text)),
              match.range == NSRange(text.startIndex..<text.endIndex, in: text) else { return nil }
        let s = text as NSString
        return (0..<match.numberOfRanges).map { i in
            let range = match.range(at: i)
            return range.location == NSNotFound ? "" : s.substring(with: range)
        }
    }

    /// Untrusted model proposals may only prefill an editable form or suggest a navigation card.
    public static func model(response: Data, now: Date = .now) -> ChatWritePlan? {
        guard response.count <= 1_048_576,
              let object = try? AIProposalDecoder.payload(from: AIStreamDecoder.normalizedChatBody(from: response)),
              let raw = object["write"] else { return nil }
        guard object.count == 1, let fields = raw as? [String: Any],
              fields.count <= 28, JSONSerialization.isValidJSONObject(fields),
              let data = try? JSONSerialization.data(withJSONObject: fields),
              let proposal = try? JSONDecoder().decode(Proposal.self, from: data) else { return .clarify }
        if let route = proposal.open {
            return fields.count == 1 ? .open(route) : .clarify
        }
        guard proposal.baby == "Current", let card = proposal.card,
              Set(fields.keys).isSubset(of: allowedFields(card)) else { return .clarify }
        var d = EventDraft(card: card, now: now)
        guard proposal.apply(to: &d, now: now) else { return .clarify }
        return .review(d)
    }

    private static func allowedFields(_ card: HomeCard) -> Set<String> {
        var fields: Set<String> = ["baby","card","start","minutesAgo","notes"]
        if card.eventKind.hasDuration || card == .solids || card.eventKind == .bottle { fields.insert("end") }
        switch card {
        case .breast: fields.formUnion(["leftMinutes","rightMinutes"])
        case .formula, .breastBottle, .water: fields.insert("amountML")
        case .wet, .dirty, .diaperChange: fields.formUnion(["diaper","stool"])
        case .solids: fields.formUnion(["foods","waterML"])
        case .sleep: fields.insert("durationMinutes")
        case .pump: fields.formUnion(["durationMinutes","leftML","rightML"])
        case .growth: fields.formUnion(["weightKg","lengthCm","headCm"])
        case .medicine: fields.formUnion(["medicineName","dose"])
        case .temperature: fields.insert("temperatureC")
        case .supplement, .vaccine: fields.insert("name")
        case .bath, .outing, .custom: fields.formUnion(["name","durationMinutes"])
        case .memo: break
        }
        return fields
    }

    private struct Food: Decodable {
        var name: String
        var spoons: Double?
    }
    private struct Proposal: Decodable {
        var open: ChatWriteDestination?
        var baby: String?
        var card: HomeCard?
        var start: String?
        var end: String?
        var minutesAgo: Double?
        var durationMinutes: Double?
        var notes: String?
        var amountML: Double?
        var leftMinutes: Double?
        var rightMinutes: Double?
        var leftML: Double?
        var rightML: Double?
        var foods: [Food]?
        var waterML: Double?
        var diaper: DiaperKind?
        var stool: StoolDetail?
        var weightKg: Double?
        var lengthCm: Double?
        var headCm: Double?
        var medicineName: String?
        var dose: String?
        var temperatureC: Double?
        var name: String?

        func apply(to d: inout EventDraft, now: Date) -> Bool {
            let values = [minutesAgo, durationMinutes, amountML, leftMinutes, rightMinutes, leftML, rightML,
                          waterML, weightKg, lengthCm, headCm, temperatureC]
            let strings = [notes, medicineName, dose, name].compactMap { $0 }
            guard values.compactMap({ $0 }).allSatisfy({ $0.isFinite && (0...1_000_000).contains($0) }),
                  strings.allSatisfy({ $0.utf8.count <= 8192 }),
                  (foods?.count ?? 0) <= 50,
                  (foods ?? []).allSatisfy({ !$0.name.isEmpty && $0.name.utf8.count <= 256
                      && ($0.spoons.map { $0.isFinite && (0...10000).contains($0) } ?? true) }),
                  !(start != nil && minutesAgo != nil), !(end != nil && durationMinutes != nil) else { return false }
            let parser = ISO8601DateFormatter()
            func date(_ s: String) -> Date? {
                if let date = parser.date(from: s) { return date }
                let fractional = ISO8601DateFormatter()
                fractional.formatOptions = [.withInternetDateTime, .withFractionalSeconds]
                return fractional.date(from: s)
            }
            let explicitStart = start.flatMap(date) ?? minutesAgo.map { now.addingTimeInterval(-60 * $0) }
            let explicitEnd = end.flatMap(date)
            guard start == nil || explicitStart != nil, end == nil || explicitEnd != nil else { return false }
            // Ordinary manual editors may suggest 15 minutes / one hour. A model-created proposal
            // must not present that suggestion as something the caregiver actually reported.
            if [.sleep, .pump, .breastfeed].contains(d.kind) {
                d.startDate = now
                d.endDate = now
                d.pumpDuration = 0
            }
            if let explicitStart { d.startDate = explicitStart }
            if let explicitEnd {
                if explicitStart == nil && d.kind.hasDuration { d.startDate = explicitEnd }
                guard explicitEnd >= d.startDate else { return false }
                d.endDate = explicitEnd
            }
            if let durationMinutes {
                if explicitStart == nil { d.startDate = now.addingTimeInterval(-durationMinutes * 60) }
                d.endDate = d.startDate.addingTimeInterval(durationMinutes * 60)
            } else if explicitStart != nil && explicitEnd == nil && d.endDate != nil {
                // Do not accidentally create a running timer or copy a fabricated duration.
                d.endDate = d.startDate
            }
            if let leftMinutes { d.leftSeconds = leftMinutes * 60 }
            if let rightMinutes { d.rightSeconds = rightMinutes * 60 }
            if d.kind == .breastfeed, d.leftSeconds + d.rightSeconds > 0 {
                if explicitStart == nil { d.startDate = (explicitEnd ?? now).addingTimeInterval(-d.leftSeconds - d.rightSeconds) }
                let nursingEnd = d.startDate.addingTimeInterval(d.leftSeconds + d.rightSeconds)
                if let explicitEnd, abs(nursingEnd.timeIntervalSince(explicitEnd)) > 1 { return false }
                d.endDate = nursingEnd
            }
            if d.kind == .pump, let end = d.endDate { d.pumpDuration = max(0, end.timeIntervalSince(d.startDate)) }
            if let notes { d.notes = notes }
            if let amountML { d.amountML = amountML }
            if let leftML { d.leftML = leftML }
            if let rightML { d.rightML = rightML }
            if let foods { d.solids.items = foods.map { SolidsFood(name: $0.name, spoons: $0.spoons) }; d.foodName = d.solids.namesSummary }
            if let waterML { d.solids.waterML = waterML }
            if let diaper { d.diaperKind = diaper }
            if let stool {
                guard d.diaperKind.isDirty else { return false }
                d.stoolDetail = stool
            }
            if let weightKg { d.weightKg = weightKg }
            if let lengthCm { d.lengthCm = lengthCm }
            if let headCm { d.headCm = headCm }
            if let temperatureC { d.temperatureC = temperatureC }
            if let name { d.activityName = name }
            if let medicineName { d.medicineName = medicineName }
            if let dose { d.dose = dose }
            return true
        }
    }
}

extension ChatWriteDestination: Codable {}
