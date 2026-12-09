import Foundation

/// Value-type editing buffer so Cancel discards changes.
public struct EventDraft: Equatable {
    public var kind: EventKind
    public var startDate: Date
    public var endDate: Date?
    public var notes: String
    public var leftSeconds: TimeInterval
    public var rightSeconds: TimeInterval
    public var lastSide: BreastSide?
    public var pumpDuration: TimeInterval
    public var amountML: Double
    public var bottleContent: BottleContent
    public var foodName: String
    public var solids: SolidsDetail
    public var diaperKind: DiaperKind
    public var stoolDetail: StoolDetail
    public var leftML: Double
    public var rightML: Double
    public var weightKg: Double
    public var lengthCm: Double
    public var headCm: Double
    public var medicineName: String
    public var dose: String
    public var temperatureC: Double
    public var activityName: String
    public var vaccineDoseID: String? = nil

    /// New-entry defaults.
    public init(kind: EventKind, now: Date = .now) {
        self.kind = kind
        self.startDate = now
        self.endDate = nil
        self.notes = ""
        self.leftSeconds = 0
        self.rightSeconds = 0
        self.lastSide = nil
        self.pumpDuration = 0
        self.amountML = 0
        self.bottleContent = .formula
        self.foodName = ""
        self.solids = .empty
        self.diaperKind = .wet
        self.stoolDetail = .empty
        self.leftML = 0
        self.rightML = 0
        self.weightKg = 0
        self.lengthCm = 0
        self.headCm = 0
        self.medicineName = ""
        self.dose = ""
        self.temperatureC = 0
        self.activityName = ""

        switch kind {
        case .sleep:
            startDate = now.addingTimeInterval(-3600)
            endDate = now
        case .breastfeed:
            startDate = now.addingTimeInterval(-900)
            endDate = startDate // manual entry, not a running timer
        case .pump:
            startDate = now.addingTimeInterval(-900)
            pumpDuration = 900
            endDate = startDate.addingTimeInterval(900)
        case .bath, .outing:
            endDate = startDate // instant manual record; nil explicitly starts the timer
        default:
            break
        }
    }

    /// A blank form for a widget tap. Nothing is saved until the editor's Save button.
    public init(card: HomeCard, now: Date = .now) {
        switch card {
        case .breast:
            self.init(kind: .breastfeed, now: now)
        case .formula:
            self.init(kind: .bottle, now: now)
            bottleContent = .formula
        case .wet:
            self.init(kind: .diaper, now: now)
            diaperKind = .wet
        case .dirty:
            self.init(kind: .diaper, now: now)
            diaperKind = .dirty
        case .diaperChange:
            self.init(kind: .diaper, now: now)
            diaperKind = .dry
        case .breastBottle:
            self.init(kind: .bottle, now: now)
            bottleContent = .breastMilk
        default:
            self.init(kind: card.eventKind, now: now)
        }
    }

    public init(event: LogEvent) {
        let start = event.startDate ?? .now
        self.init(kind: event.kind, now: start)
        self.startDate = start
        self.endDate = event.endDate
        self.notes = event.notes ?? ""
        self.leftSeconds = event.leftSeconds
        self.rightSeconds = event.rightSeconds
        self.lastSide = event.lastSide
        if event.kind == .pump, let end = event.endDate {
            self.pumpDuration = max(0, end.timeIntervalSince(start))
        } else if event.kind == .pump {
            self.pumpDuration = 0
        }
        self.amountML = event.amountML
        self.bottleContent = event.bottleContent ?? .formula
        self.foodName = event.foodName ?? ""
        if event.kind == .solids {
            self.solids = SolidsDetail.reading(foodName: event.foodName, json: event.solidsDetail)
        }
        self.diaperKind = event.diaperKind ?? .wet
        self.stoolDetail = event.stoolDetail
        self.leftML = event.leftML
        self.rightML = event.rightML
        self.weightKg = event.weightKg
        self.lengthCm = event.lengthCm
        self.headCm = event.headCm
        self.medicineName = event.medicineName ?? ""
        self.dose = event.dose ?? ""
        self.temperatureC = event.temperatureC
        self.activityName = event.activityName
        self.vaccineDoseID = event.vaccineDoseID
    }

    public var isRunning: Bool { kind.isTimerBased && endDate == nil }

    /// nil when savable.
    public var validationMessage: String? {
        if !startDate.timeIntervalSinceReferenceDate.isFinite ||
            endDate?.timeIntervalSinceReferenceDate.isFinite == false {
            return "Enter a valid time."
        }
        if startDate > Date.now.addingTimeInterval(60) {
            return "The start time can't be in the future."
        }
        if (kind == .bottle || kind == .solids), let endDate, endDate < startDate {
            return "The end time must be after the start time."
        }
        switch kind {
        case .sleep:
            if let endDate {
                if endDate <= startDate { return "The end time must be after the start time." }
                if endDate.timeIntervalSince(startDate) > 24 * 3600 { return "A sleep can't be longer than 24 hours." }
            }
        case .breastfeed:
            if ![leftSeconds, rightSeconds].allSatisfy({ $0.isFinite && $0 >= 0 && $0 <= 24 * 3600 }) ||
                leftSeconds + rightSeconds > 24 * 3600 {
                return "Enter a valid nursing duration."
            }
            if !isRunning, leftSeconds + rightSeconds <= 0 {
                return "Enter how long you nursed on at least one side."
            }
        case .bottle:
            if !amountML.isFinite || amountML <= 0 || amountML > 10_000 { return "Enter the amount." }
        case .pump:
            if ![leftML, rightML].allSatisfy({ $0.isFinite && $0 >= 0 && $0 <= 10_000 }) ||
                !pumpDuration.isFinite || pumpDuration < 0 || pumpDuration > 24 * 3600 ||
                leftML + rightML <= 0 {
                return "Enter the amount pumped."
            }
        case .growth:
            if !weightKg.isFinite || weightKg < 0 || weightKg > 500 ||
                !lengthCm.isFinite || lengthCm < 0 || lengthCm > 300 ||
                !headCm.isFinite || headCm < 0 || headCm > 150 ||
                (weightKg == 0 && lengthCm == 0 && headCm == 0) { return "Enter at least one measurement." }
        case .medicine:
            if medicineName.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty { return "Enter the medicine name." }
        case .water:
            if !amountML.isFinite || amountML <= 0 || amountML > 10_000 { return "Enter the amount." }
        case .temperature:
            if !temperatureC.isFinite || !(20...50).contains(temperatureC) { return "Enter a valid temperature." }
        case .supplement, .vaccine:
            if Self.trimmedOrNil(activityName) == nil { return "Enter a name." }
        case .memo:
            if Self.trimmedOrNil(notes) == nil { return "Enter a note." }
        case .bath, .outing, .custom:
            if kind == .custom, Self.trimmedOrNil(activityName) == nil { return "Enter a name." }
            if let endDate, endDate < startDate { return "The end time must be after the start time." }
        case .solids:
            let amounts = [solids.waterML].compactMap { $0 } + solids.items.compactMap(\.spoons)
            if !amounts.allSatisfy({ $0.isFinite && $0 >= 0 && $0 <= 10_000 }) {
                return "Enter a valid solids amount."
            }
        case .diaper:
            break
        }
        return nil
    }

    /// Writes the fields relevant to this kind into `event`.
    public func apply(to event: LogEvent, now: Date = .now) {
        event.kind = kind
        event.startDate = startDate
        event.notes = Self.trimmedOrNil(notes)
        event.modifiedAt = now

        switch kind {
        case .sleep:
            event.endDate = endDate
        case .breastfeed:
            guard !isRunning else { return } // running timer: only start + notes
            event.leftSeconds = leftSeconds
            event.rightSeconds = rightSeconds
            event.lastSide = lastSide
            event.activeSide = nil
            event.activeSideStartedAt = nil
            event.endDate = startDate.addingTimeInterval(leftSeconds + rightSeconds)
        case .bottle:
            event.endDate = endDate
            event.amountML = amountML
            event.bottleContent = bottleContent
        case .solids:
            event.endDate = endDate
            event.solidsDetail = solids.json
            let summary = solids.namesSummary
            event.foodName = summary.isEmpty ? Self.trimmedOrNil(foodName) : summary
        case .diaper:
            event.endDate = nil
            event.diaperKind = diaperKind
            event.stoolDetail = stoolDetail
        case .pump:
            event.leftML = leftML
            event.rightML = rightML
            event.endDate = startDate.addingTimeInterval(pumpDuration)
        case .growth:
            event.endDate = nil
            event.weightKg = weightKg
            event.lengthCm = lengthCm
            event.headCm = headCm
        case .medicine:
            event.endDate = nil
            event.medicineName = Self.trimmedOrNil(medicineName)
            event.dose = Self.trimmedOrNil(dose)
        case .water:
            event.endDate = nil
            event.amountML = amountML
        case .temperature:
            event.endDate = nil
            event.setRecordDetail(temperatureC: temperatureC)
        case .supplement, .vaccine:
            event.endDate = nil
            event.setRecordDetail(name: Self.trimmedOrNil(activityName),
                                  vaccineDoseID: kind == .vaccine ? vaccineDoseID : nil)
        case .memo:
            event.endDate = nil
        case .bath, .outing, .custom:
            event.endDate = endDate
            event.setRecordDetail(name: Self.trimmedOrNil(activityName))
        }
    }

    private static func trimmedOrNil(_ text: String) -> String? {
        let trimmed = text.trimmingCharacters(in: .whitespacesAndNewlines)
        return trimmed.isEmpty ? nil : trimmed
    }
}
