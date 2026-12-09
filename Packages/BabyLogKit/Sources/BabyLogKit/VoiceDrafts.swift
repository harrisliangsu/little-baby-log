import Foundation

/// Frozen at the moment recording starts. Relative phrases are measured from here, not from when a reply arrives.
public struct VoiceAnchor: Equatable, Sendable {
    public var startedAt: Date
    public var timeZone: TimeZone

    public init(startedAt: Date, timeZone: TimeZone) {
        self.startedAt = startedAt
        self.timeZone = timeZone
    }

    public var iso8601: String {
        let formatter = ISO8601DateFormatter()
        formatter.timeZone = timeZone
        formatter.formatOptions = [.withInternetDateTime]
        return formatter.string(from: startedAt)
    }

    public func adding(minutes: Int) -> Date {
        var calendar = Calendar(identifier: .gregorian)
        calendar.timeZone = timeZone
        return calendar.date(byAdding: .minute, value: minutes, to: startedAt) ?? startedAt.addingTimeInterval(TimeInterval(minutes * 60))
    }
}

public enum VoiceUncertainty: String, Codable, Equatable, Hashable, Sendable {
    case baby, kind, time, amount, detail
}

public enum VoiceNextStep: Equatable, Sendable {
    case preview
    case manual
    case discard

    /// Cancel drops the transcript. A failed or empty recognition goes back to typing. A stopped transcript can be previewed.
    public static func after(stopped: Bool, transcript: String?, failed: Bool) -> VoiceNextStep {
        guard stopped else { return .discard }
        if failed { return .manual }
        let trimmed = transcript?.trimmingCharacters(in: .whitespacesAndNewlines) ?? ""
        return trimmed.isEmpty ? .manual : .preview
    }
}

public struct VoiceNameMap: Equatable, Sendable {
    public var currentName: String
    public var tokenToName: [String: String]
    public var mentionedTokens: [String]

    public init(currentName: String, tokenToName: [String: String], mentionedTokens: [String]) {
        self.currentName = currentName
        self.tokenToName = tokenToName
        self.mentionedTokens = mentionedTokens
    }
}

public struct VoiceModelItem: Equatable, Sendable {
    public var kind: String?
    public var baby: String?
    public var minutesAgo: Int?
    public var start: String?
    public var amountML: Double?
    public var durationMinutes: Int?
    public var diaper: String?
    public var bottle: String?
    public var side: String?
    public var food: String?
    public var medicine: String?
    public var uncertain: [String]

    public init(
        kind: String? = nil,
        baby: String? = nil,
        minutesAgo: Int? = nil,
        start: String? = nil,
        amountML: Double? = nil,
        durationMinutes: Int? = nil,
        diaper: String? = nil,
        bottle: String? = nil,
        side: String? = nil,
        food: String? = nil,
        medicine: String? = nil,
        uncertain: [String] = []
    ) {
        self.kind = kind
        self.baby = baby
        self.minutesAgo = minutesAgo
        self.start = start
        self.amountML = amountML
        self.durationMinutes = durationMinutes
        self.diaper = diaper
        self.bottle = bottle
        self.side = side
        self.food = food
        self.medicine = medicine
        self.uncertain = uncertain
    }
}

public struct VoiceItemDraft: Identifiable, Equatable, Sendable {
    public var id: UUID
    public var kind: EventKind?
    public var start: Date?
    public var amountML: Double?
    public var durationMinutes: Int?
    public var diaper: DiaperKind?
    public var bottle: BottleContent?
    public var side: BreastSide?
    public var food: String?
    public var medicine: String?
    public var assignedBabyName: String
    public var conflictsWithCurrentBaby: Bool
    public var uncertain: Set<VoiceUncertainty>
    public var candidateNames: [String]

    public var canWrite: Bool {
        guard let kind, start != nil, uncertain.isEmpty, !conflictsWithCurrentBaby else { return false }
        switch kind {
        case .bottle:
            return (amountML ?? 0) > 0 && bottle != nil
        case .diaper:
            return diaper != nil
        case .sleep:
            let minutes = durationMinutes ?? 0
            return minutes > 0 && minutes <= 24 * 60
        case .breastfeed:
            return (durationMinutes ?? 0) > 0 && side != nil
        case .solids:
            return true
        case .pump, .growth, .medicine, .temperature, .water, .supplement, .vaccine, .memo, .bath, .outing, .custom:
            return false
        }
    }

    /// Clears uncertainty flags whose values are already present. A baby conflict stays blocked.
    public func confirmed() -> VoiceItemDraft? {
        guard !conflictsWithCurrentBaby, !uncertain.contains(.baby) else { return nil }
        var copy = self
        if kind != nil { copy.uncertain.remove(.kind) }
        if start != nil { copy.uncertain.remove(.time) }
        if (amountML ?? 0) > 0 { copy.uncertain.remove(.amount) }
        if copy.detailIsComplete { copy.uncertain.remove(.detail) }
        guard copy.canWrite else { return nil }
        return copy
    }

    public mutating func confirmBaby(_ name: String) {
        assignedBabyName = name
        conflictsWithCurrentBaby = false
        uncertain.remove(.baby)
    }

    public func eventDraft() -> EventDraft? {
        guard canWrite, let kind, let start else { return nil }
        return makeDraft(kind: kind, start: start)
    }

    /// A form the person can still edit. Nothing is stored until that form is saved.
    public func editableDraft(fallbackStart: Date) -> EventDraft? {
        guard let kind, !conflictsWithCurrentBaby, !uncertain.contains(.baby) else { return nil }
        return makeDraft(kind: kind, start: start ?? fallbackStart)
    }

    private var detailIsComplete: Bool {
        switch kind {
        case .bottle: return bottle != nil && (amountML ?? 0) > 0
        case .diaper: return diaper != nil
        case .sleep: return (durationMinutes ?? 0) > 0
        case .breastfeed: return (durationMinutes ?? 0) > 0 && side != nil
        case .solids: return true
        default: return false
        }
    }

    private func makeDraft(kind: EventKind, start: Date) -> EventDraft {
        var draft = EventDraft(kind: kind, now: start)
        draft.startDate = start
        switch kind {
        case .bottle:
            draft.endDate = nil
            draft.amountML = amountML ?? 0
            draft.bottleContent = bottle ?? .formula
        case .diaper:
            draft.endDate = nil
            draft.diaperKind = diaper ?? .wet
        case .sleep:
            let seconds = TimeInterval((durationMinutes ?? 0) * 60)
            draft.endDate = seconds > 0 ? start.addingTimeInterval(seconds) : nil
        case .breastfeed:
            let seconds = TimeInterval((durationMinutes ?? 0) * 60)
            if side == .right {
                draft.rightSeconds = seconds
                draft.leftSeconds = 0
                draft.lastSide = .right
            } else if side == .left {
                draft.leftSeconds = seconds
                draft.rightSeconds = 0
                draft.lastSide = .left
            }
            draft.endDate = seconds > 0 ? start.addingTimeInterval(seconds) : nil
        case .solids:
            draft.endDate = nil
            draft.foodName = food ?? ""
        case .pump:
            draft.pumpDuration = TimeInterval((durationMinutes ?? 0) * 60)
            draft.leftML = amountML ?? 0
            draft.rightML = 0
        case .medicine:
            draft.endDate = nil
            draft.medicineName = medicine ?? ""
        case .growth:
            draft.endDate = nil
        case .temperature, .water, .supplement, .vaccine, .memo, .bath, .outing, .custom:
            break
        }
        return draft
    }
}

public enum VoiceDrafts {
    public static func items(from data: Data) throws -> [VoiceModelItem] {
        let object = try AIProposalDecoder.payload(from: data)
        guard let rows = object["items"] as? [[String: Any]] else { throw AIClientError.unreadable }
        return rows.map { row in
            VoiceModelItem(
                kind: row["kind"] as? String,
                baby: row["baby"] as? String,
                minutesAgo: intValue(row["minutesAgo"]),
                start: row["start"] as? String,
                amountML: doubleValue(row["amountML"]),
                durationMinutes: intValue(row["durationMinutes"]),
                diaper: row["diaper"] as? String,
                bottle: row["bottle"] as? String,
                side: row["side"] as? String,
                food: row["food"] as? String,
                medicine: row["medicine"] as? String,
                uncertain: row["uncertain"] as? [String] ?? []
            )
        }
    }

    /// The exact text that would be sent. Baby names are replaced with tokens. Audio is not included.
    public static func outbound(
        transcript: String,
        anchor: VoiceAnchor,
        currentBaby: String,
        otherBabies: [String],
        provider: AIProviderID
    ) -> (preview: AISendPreview, map: VoiceNameMap)? {
        let spoken = transcript.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !spoken.isEmpty else { return nil }
        let redacted = redact(transcript: spoken, currentBaby: currentBaby, otherBabies: otherBabies)
        let instruction = """
        锚点 \(anchor.iso8601) \(anchor.timeZone.identifier)。只返回一个 json 对象。问好或提问时只写 {"text":"回答"}，不要下医疗结论，不要编造没有的数据。记护理时写 {"text":"一句人话","items":[{"kind":null,"baby":null,"minutesAgo":null,"start":null,"amountML":null,"durationMinutes":null,"diaper":null,"bottle":null,"side":null,"food":null,"medicine":null,"uncertain":[]}]}。kind 只能是 sleep, breastfeed, bottle, solids, diaper, pump, growth, medicine。相对时间用 minutesAgo，从锚点往前数。不确定就放进 uncertain，不要猜。宝宝只用 Current、Baby2 这类代号。
        \(redacted.text)
        """
        let preview = AISendPreview(
            provider: provider,
            task: .recordDraft,
            userText: instruction,
            removedBabyNames: redacted.replaced
        )
        return (preview, redacted.map)
    }

    public static func resolve(items: [VoiceModelItem], anchor: VoiceAnchor, map: VoiceNameMap) -> [VoiceItemDraft] {
        items.map { resolve($0, anchor: anchor, map: map) }
    }

    public static func redact(transcript: String, currentBaby: String, otherBabies: [String]) -> (text: String, map: VoiceNameMap, replaced: Bool) {
        let current = currentBaby.trimmingCharacters(in: .whitespacesAndNewlines)
        var pairs: [(String, String)] = []
        var tokenToName: [String: String] = [:]
        if !current.isEmpty {
            pairs.append((current, "Current"))
            tokenToName["Current"] = current
        }
        var index = 2
        for name in otherBabies {
            let trimmed = name.trimmingCharacters(in: .whitespacesAndNewlines)
            guard !trimmed.isEmpty, trimmed.caseInsensitiveCompare(current) != .orderedSame else { continue }
            guard !tokenToName.values.contains(where: { $0.caseInsensitiveCompare(trimmed) == .orderedSame }) else { continue }
            let token = "Baby\(index)"
            index += 1
            pairs.append((trimmed, token))
            tokenToName[token] = trimmed
        }
        let outcome = replaceNames(in: transcript, pairs: pairs)
        let map = VoiceNameMap(currentName: current, tokenToName: tokenToName, mentionedTokens: outcome.mentioned)
        return (outcome.text, map, outcome.replaced)
    }

    private static let singleCharCareCompounds: Set<String> = [
        "小便", "小睡", "大便", "奶瓶", "奶粉", "母乳", "亲喂", "喂奶", "吸奶", "泵奶",
        "喝奶", "吃奶", "吐奶", "溢奶", "喝水", "饮水", "温水", "睡眠", "睡觉", "入睡",
        "醒来", "辅食", "尿布", "尿片", "尿裤", "纸尿", "洗澡", "沐浴", "体温", "体重",
        "身高", "身长", "头围", "疫苗", "接种", "用药", "吃药", "外出", "出门", "记录",
        "提醒", "宝宝", "孩子", "今天", "昨天", "明天", "上午", "下午", "晚上", "凌晨",
        "小时", "分钟",
    ]

    /// Single-pass longest-first redaction so replacements never cascade into inserted tokens,
    /// ASCII names respect alphanumeric word boundaries, and single-character CJK names don't
    /// corrupt common care compounds like 小便 / 小睡 / 大便.
    static func replaceNames(in text: String, pairs rawPairs: [(String, String)]) -> (text: String, mentioned: [String], replaced: Bool) {
        var unique: [(String, String)] = []
        for (name, token) in rawPairs {
            let trimmed = name.trimmingCharacters(in: .whitespacesAndNewlines)
            guard !trimmed.isEmpty else { continue }
            guard !unique.contains(where: { $0.0.caseInsensitiveCompare(trimmed) == .orderedSame }) else { continue }
            unique.append((trimmed, token))
        }
        guard !unique.isEmpty, !text.isEmpty else { return (text, [], false) }
        unique.sort { $0.0.count > $1.0.count }

        func isASCIIAlnum(_ ch: Character?) -> Bool {
            guard let scalar = ch?.unicodeScalars.first, ch?.unicodeScalars.count == 1 else { return false }
            return (scalar.value >= 48 && scalar.value <= 57)
                || (scalar.value >= 65 && scalar.value <= 90)
                || (scalar.value >= 97 && scalar.value <= 122)
        }

        let pattern = unique.map { name, _ in
            let escaped = NSRegularExpression.escapedPattern(for: name)
            let prefix = isASCIIAlnum(name.first) ? "(?<![A-Za-z0-9])" : ""
            let suffix = isASCIIAlnum(name.last) ? "(?![A-Za-z0-9])" : ""
            return prefix + escaped + suffix
        }.joined(separator: "|")

        guard let regex = try? NSRegularExpression(pattern: pattern, options: [.caseInsensitive]) else {
            return (text, [], false)
        }

        let matches = regex.matches(in: text, range: NSRange(text.startIndex..<text.endIndex, in: text))
        guard !matches.isEmpty else { return (text, [], false) }

        var output = ""
        output.reserveCapacity(text.count)
        var cursor = text.startIndex
        var mentioned: [String] = []
        var seenTokens = Set<String>()
        var replaced = false

        for match in matches {
            guard let range = Range(match.range, in: text), range.lowerBound >= cursor else { continue }
            let matched = String(text[range])
            guard let pair = unique.first(where: { $0.0.caseInsensitiveCompare(matched) == .orderedSame }) else { continue }

            if pair.0.count == 1 && !isASCIIAlnum(pair.0.first) {
                var isCompound = false
                if range.upperBound < text.endIndex {
                    let next = text.index(after: range.upperBound)
                    if singleCharCareCompounds.contains(String(text[range.lowerBound..<next])) {
                        isCompound = true
                    }
                }
                if !isCompound && range.lowerBound > text.startIndex {
                    let prev = text.index(before: range.lowerBound)
                    if singleCharCareCompounds.contains(String(text[prev..<range.upperBound])) {
                        isCompound = true
                    }
                }
                if isCompound { continue }
            }

            output.append(contentsOf: text[cursor..<range.lowerBound])
            output.append(pair.1)
            cursor = range.upperBound
            replaced = true
            if seenTokens.insert(pair.1).inserted {
                mentioned.append(pair.1)
            }
        }

        output.append(contentsOf: text[cursor..<text.endIndex])
        return (output, mentioned, replaced)
    }

    private static func resolve(_ item: VoiceModelItem, anchor: VoiceAnchor, map: VoiceNameMap) -> VoiceItemDraft {
        var uncertain = Set(item.uncertain.compactMap(VoiceUncertainty.init(rawValue:)))
        let kind = item.kind.flatMap(EventKind.init(rawValue:))
        if kind == nil { uncertain.insert(.kind) }

        let start = resolvedStart(item, anchor: anchor)
        if start == nil { uncertain.insert(.time) }

        let amount = item.amountML
        let duration = item.durationMinutes
        let diaper = item.diaper.flatMap(DiaperKind.init(rawValue:))
        let bottle = item.bottle.flatMap(BottleContent.init(rawValue:))
        let side = item.side.flatMap(BreastSide.init(rawValue:))

        if kind == .bottle, (amount ?? 0) <= 0 { uncertain.insert(.amount) }
        if kind == .bottle, bottle == nil { uncertain.insert(.detail) }
        if kind == .diaper, diaper == nil { uncertain.insert(.detail) }
        if kind == .sleep || kind == .breastfeed, (duration ?? 0) <= 0 { uncertain.insert(.detail) }
        if kind == .breastfeed, side == nil { uncertain.insert(.detail) }
        if kind == .pump || kind == .growth || kind == .medicine { uncertain.insert(.detail) }

        let baby = assignBaby(item.baby, map: map)
        if baby.conflict || baby.uncertain { uncertain.insert(.baby) }

        let names = map.tokenToName.values.sorted { lhs, rhs in
            if lhs == map.currentName { return true }
            if rhs == map.currentName { return false }
            return lhs < rhs
        }

        return VoiceItemDraft(
            id: UUID(),
            kind: kind,
            start: start,
            amountML: amount,
            durationMinutes: duration,
            diaper: diaper,
            bottle: bottle,
            side: side,
            food: item.food,
            medicine: item.medicine,
            assignedBabyName: baby.name,
            conflictsWithCurrentBaby: baby.conflict,
            uncertain: uncertain,
            candidateNames: names
        )
    }

    private static func resolvedStart(_ item: VoiceModelItem, anchor: VoiceAnchor) -> Date? {
        if let minutes = item.minutesAgo {
            return anchor.adding(minutes: -minutes)
        }
        guard let raw = item.start?.trimmingCharacters(in: .whitespacesAndNewlines), !raw.isEmpty, raw != "null" else {
            return nil
        }
        let formatter = ISO8601DateFormatter()
        formatter.formatOptions = [.withInternetDateTime]
        if let date = formatter.date(from: raw) { return date }
        formatter.formatOptions = [.withInternetDateTime, .withFractionalSeconds]
        return formatter.date(from: raw)
    }

    private static func assignBaby(_ raw: String?, map: VoiceNameMap) -> (name: String, conflict: Bool, uncertain: Bool) {
        let token = normalizedToken(raw)
        let others = map.mentionedTokens.filter { $0 != "Current" }
        let mentionsCurrent = map.mentionedTokens.contains("Current")
        if let token, token != "Current", let name = map.tokenToName[token] {
            return (name, true, false)
        }
        if others.count == 1, !mentionsCurrent, let name = map.tokenToName[others[0]] {
            return (name, true, false)
        }
        if let token, token != "Current" {
            return (map.currentName, false, true)
        }
        if !others.isEmpty, token == nil {
            return (map.currentName, false, true)
        }
        return (map.currentName, false, false)
    }

    private static func normalizedToken(_ raw: String?) -> String? {
        guard let raw else { return nil }
        let trimmed = raw.trimmingCharacters(in: .whitespacesAndNewlines)
        if trimmed.isEmpty || trimmed == "null" { return nil }
        if trimmed.caseInsensitiveCompare("Current") == .orderedSame { return "Current" }
        return trimmed
    }

    private static func intValue(_ value: Any?) -> Int? {
        if value is NSNull { return nil }
        if let int = value as? Int { return int }
        if let double = value as? Double { return Int(double) }
        if let number = value as? NSNumber { return number.intValue }
        return nil
    }

    private static func doubleValue(_ value: Any?) -> Double? {
        if value is NSNull { return nil }
        if let double = value as? Double { return double }
        if let int = value as? Int { return Double(int) }
        if let number = value as? NSNumber { return number.doubleValue }
        return nil
    }
}

public struct SummaryFact: Equatable, Sendable, Identifiable {
    public var id: String
    public var line: String

    public init(id: String, line: String) {
        self.id = id
        self.line = line
    }
}

public enum HistorySummaryText {
    /// Facts already counted on the phone. The model is told not to add percentiles or a health conclusion.
    public static func userText(total: String, facts: [SummaryFact], language: ResolvedLanguage = .zh) -> String {
        let body = facts.map(\.line).joined(separator: "\n")
        if language == .en {
            return """
            Write a one-sentence summary based only on the recorded facts below. Do not add percentiles, medical conclusions, or counts/amounts not listed.
            Total: \(total)
            \(body)
            Return JSON {"text":"..."}.
            """
        }
        return """
        只根据下面这些已经发生的记录写一句摘要。不要写百分位，不要下健康结论，不要补充没有出现的次数或数量。
        合计: \(total)
        \(body)
        返回 JSON {"text":"..."}。
        """
    }
}
