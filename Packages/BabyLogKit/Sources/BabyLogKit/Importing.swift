import Foundation

// Local import of the versioned schema described in docs/import-and-ai.md.
// Parsed rows are values. Nothing here talks to a model, a network, or Core Data.
// A file that is not schema 1 is rejected. This does not claim to read any other app.

public enum ImportProblem: Equatable, Sendable {
    case badEncoding
    case unsupportedVersion
    case missingHeader
    case badDate
    case missingStart
    case endBeforeStart
    case unknownKind(String)
    case unknownUnit(String)
    case unknownValue(String)
    case missingAmount
    case missingDiaper
    case amountNeedsReview
    case unmappedBaby
}

public struct ImportField: Equatable, Sendable {
    public var babyName: String
    public var babyId: UUID?
    public var externalId: String?
    public var kind: EventKind?
    public var start: Date?
    public var end: Date?
    public var amountML: Double?
    public var bottleContent: BottleContent?
    public var leftSeconds: Double
    public var rightSeconds: Double
    public var diaper: DiaperKind?
    public var food: String
    public var pumpedLeftML: Double
    public var pumpedRightML: Double
    public var weightKg: Double
    public var lengthCm: Double
    public var headCm: Double
    public var medicine: String
    public var dose: String
    public var notes: String
    public var temperatureC: Double = 0
    public var activityName: String = ""
    public var vaccineDoseID: String? = nil
    public var solidsDetail: SolidsDetail? = nil
    public var stoolDetail: StoolDetail? = nil

    /// Protects the writer and views even when a row comes from a legacy adapter,
    /// rather than the standard decoder. These are generous storage limits.
    var hasSafeMeasurements: Bool {
        let values = [leftSeconds, rightSeconds, pumpedLeftML, pumpedRightML,
                      weightKg, lengthCm, headCm, amountML ?? 0]
        if let solidsDetail {
            guard kind == .solids, solidsDetail.items.count <= 100,
                  Set(solidsDetail.items.map(\.id)).count == solidsDetail.items.count,
                  solidsDetail.items.allSatisfy({
                      !$0.name.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty
                        && $0.name.utf8.count <= 4096
                        && (0...1_000_000_000).contains($0.spoons ?? 0)
                  }), (0...1_000_000_000).contains(solidsDetail.waterML ?? 0) else { return false }
        }
        if stoolDetail != nil && (kind != .diaper || (diaper != .dirty && diaper != .mixed)) { return false }
        if kind == .temperature && !(20...50).contains(temperatureC) { return false }
        if kind == .water && (amountML ?? 0) <= 0 { return false }
        if [.supplement, .vaccine, .custom].contains(where: { $0 == kind }),
           activityName.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty { return false }
        if kind == .memo && notes.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty { return false }
        return values.allSatisfy { $0.isFinite && (0...1_000_000_000).contains($0) }
    }

    public init() {
        babyName = ""
        leftSeconds = 0
        rightSeconds = 0
        food = ""
        pumpedLeftML = 0
        pumpedRightML = 0
        weightKg = 0
        lengthCm = 0
        headCm = 0
        medicine = ""
        dose = ""
        notes = ""
    }
}

public struct ImportRow: Equatable, Sendable, Identifiable {
    public var line: Int
    public var field: ImportField
    public var problems: [ImportProblem]
    /// Shown in the preview. They do not block a confirmed insert.
    public var notices: [String] = []
    /// Kept visible, but never inserted and never used to delete existing rows.
    public var hold: Bool = false

    public var id: Int { line }

    /// A row with any problem stays in the preview and is not inserted.
    public var blocksImport: Bool { !problems.isEmpty }
}

public struct ImportFile: Equatable, Sendable {
    public var rows: [ImportRow]
    public var fileProblems: [ImportProblem]
}

public enum ImportAction: Hashable, Sendable {
    case insert
    case skipIdempotent
    case skipCandidate
    case blocked
    case unmappedBaby
    /// Explained in the preview. Not inserted, and not a delete of existing data.
    case hold
}

public struct PlannedImport: Equatable, Sendable {
    public var line: Int
    public var action: ImportAction
    public var problems: [ImportProblem]
    public var babyID: UUID?
}

public struct KnownBaby: Equatable, Sendable {
    public var id: UUID
    public var name: String
    public init(id: UUID, name: String) {
        self.id = id
        self.name = name
    }
}

public struct KnownEvent: Equatable, Sendable {
    public var babyID: UUID
    public var externalID: String?
    public var nativeRecordID: String? = nil
    public var kind: EventKind
    public var start: Date
    public var end: Date?
    public var leftSeconds: Double
    public var rightSeconds: Double
    public var pumpedLeftML: Double
    public var pumpedRightML: Double
    public var weightKg: Double
    public var lengthCm: Double
    public var headCm: Double
    public var notes: String
    public var amountML: Double
    public var bottleContent: BottleContent?
    public var diaper: DiaperKind?
    public var food: String
    public var medicine: String
    public var dose: String
    public var temperatureC: Double
    public var activityName: String

    public init(
        babyID: UUID,
        externalID: String? = nil,
        kind: EventKind,
        start: Date,
        amountML: Double = 0,
        bottleContent: BottleContent? = nil,
        diaper: DiaperKind? = nil,
        food: String = "",
        medicine: String = "",
        dose: String = "",
        end: Date? = nil,
        leftSeconds: Double = 0,
        rightSeconds: Double = 0,
        pumpedLeftML: Double = 0,
        pumpedRightML: Double = 0,
        weightKg: Double = 0,
        lengthCm: Double = 0,
        headCm: Double = 0,
        notes: String = "",
        temperatureC: Double = 0,
        activityName: String = ""
    ) {
        self.babyID = babyID
        self.externalID = externalID
        self.kind = kind
        self.start = start
        self.amountML = amountML
        self.bottleContent = bottleContent
        self.diaper = diaper
        self.food = food
        self.medicine = medicine
        self.dose = dose
        self.end = end
        self.leftSeconds = leftSeconds
        self.rightSeconds = rightSeconds
        self.pumpedLeftML = pumpedLeftML
        self.pumpedRightML = pumpedRightML
        self.weightKg = weightKg
        self.lengthCm = lengthCm
        self.headCm = headCm
        self.notes = notes
        self.temperatureC = temperatureC
        self.activityName = activityName
    }
}

public enum StandardImporter {
    public static let schema = "littlebabylog.import"
    public static let version = 1
    static let legacyColumns = [
        "schemaVersion", "babyName", "babyId", "externalId", "kind", "start", "end",
        "amountML", "amountUnit", "bottleContent", "leftSeconds", "rightSeconds", "diaper",
        "food", "pumpedLeftML", "pumpedRightML", "weightKg", "lengthCm", "headCm",
        "medicine", "dose", "notes",
    ]

    public static let columns = legacyColumns + ["temperatureC", "activityName"]

    /// Reads headers and cells without requiring the standard schema. Used to build a mapping preview.
    public static func rawTable(data: Data) -> (headers: [String], rows: [[String: String]])? {
        guard var text = String(data: data, encoding: .utf8) else { return nil }
        if text.hasPrefix("\u{feff}") { text.removeFirst() }
        if text.trimmingCharacters(in: .whitespacesAndNewlines).hasPrefix("{") { return nil }
        var lines = splitLines(text)
        if lines.first?.hasPrefix("#") == true { lines.removeFirst() }
        guard let headerLine = lines.first else { return nil }
        let headers = parseCSVLine(headerLine)
        let rows = lines.dropFirst().compactMap { line -> [String: String]? in
            if line.trimmingCharacters(in: .whitespaces).isEmpty { return nil }
            let cells = parseCSVLine(line)
            var dict: [String: String] = [:]
            for (index, name) in headers.enumerated() where index < cells.count {
                dict[name] = cells[index]
            }
            return dict
        }
        return (headers, rows)
    }

    /// Builds a schema-1 CSV from a column mapping. Unmapped sources are dropped. Nothing is written to the store.
    public static func schemaCSV(headers: [String], rows: [[String: String]], mappings: [ColumnMapping]) -> Data {
        let bySource = Dictionary(mappings.compactMap { mapping -> (String, String)? in
            guard let target = mapping.target else { return nil }
            return (mapping.source, target)
        }, uniquingKeysWith: { first, _ in first })
        var lines = ["# littlebabylog.import 1", columns.joined(separator: ",")]
        for row in rows {
            var values: [String: String] = [:]
            for source in headers {
                if let target = bySource[source], let cell = row[source],
                   values[target] == nil || values[target]?.isEmpty == true {
                    values[target] = cell
                }
            }
            if values["schemaVersion"] == nil { values["schemaVersion"] = "1" }
            lines.append(columns.map { CSVExporter.field(values[$0] ?? "") }.joined(separator: ","))
        }
        return Data(lines.joined(separator: "\n").utf8)
    }

    public static func parse(data: Data) -> ImportFile {
        guard var text = String(data: data, encoding: .utf8) else {
            return ImportFile(rows: [], fileProblems: [.badEncoding])
        }
        if text.hasPrefix("\u{feff}") { text.removeFirst() }
        let trimmed = text.trimmingCharacters(in: .whitespacesAndNewlines)
        if trimmed.hasPrefix("{") { return parseJSON(text) }
        return parseCSV(text)
    }

    /// Distinguish same-name source babies when a file supplies their identities.
    public static func assignmentKey(_ field: ImportField) -> String {
        field.babyId.map { "baby-id:" + $0.uuidString.lowercased() } ?? normalizedName(field.babyName)
    }

    public static func plan(
        file: ImportFile,
        babies: [KnownBaby],
        events: [KnownEvent],
        assign: [String: UUID] = [:],
        includeCandidates: Set<Int> = []
    ) -> [PlannedImport] {
        let validBabyIDs = Set(babies.map(\.id))
        let byName = Dictionary(grouping: babies) { normalizedName($0.name) }
        var sourceIDsByName: [String: Set<UUID>] = [:]
        for row in file.rows {
            if let id = row.field.babyId {
                sourceIDsByName[normalizedName(row.field.babyName), default: []].insert(id)
            }
        }
        var externalIDs = Set<ExternalKey>()
        for event in events {
            for id in [event.externalID, event.nativeRecordID].compactMap({ $0 }) {
                externalIDs.insert(ExternalKey(babyID: event.babyID, value: id))
            }
        }
        var indexed = Dictionary(grouping: events) { event in
            EventKey(babyID: event.babyID, kind: event.kind.rawValue, second: second(event.start))
        }
        return file.rows.map { row in
            if row.hold {
                return PlannedImport(line: row.line, action: .hold, problems: row.problems, babyID: nil)
            }
            if row.blocksImport || !row.field.hasSafeMeasurements {
                let problems = row.problems.isEmpty ? [.unknownValue("measurement")] : row.problems
                return PlannedImport(line: row.line, action: .blocked, problems: problems, babyID: nil)
            }
            let field = row.field
            let name = normalizedName(field.babyName)
            let exact = field.babyId.flatMap { validBabyIDs.contains($0) ? $0 : nil }
            let assigned = assign[assignmentKey(field)].flatMap { validBabyIDs.contains($0) ? $0 : nil }
            let matches = (sourceIDsByName[name]?.count ?? 0) > 1 ? [] : byName[name] ?? []
            guard let babyID = exact ?? assigned ?? (matches.count == 1 ? matches.first?.id : nil) else {
                return PlannedImport(line: row.line, action: .unmappedBaby, problems: row.problems + [.unmappedBaby], babyID: nil)
            }
            guard let kind = field.kind, let start = field.start else {
                return PlannedImport(line: row.line, action: .blocked, problems: row.problems, babyID: babyID)
            }
            let external = field.externalId.map { ExternalKey(babyID: babyID, value: $0) }
            if let external, externalIDs.contains(external) {
                return PlannedImport(line: row.line, action: .skipIdempotent, problems: row.problems, babyID: babyID)
            }
            let bucket = second(start)
            let candidate = (-1...1).contains { offset in
                indexed[EventKey(babyID: babyID, kind: kind.rawValue, second: bucket + Double(offset)), default: []]
                    .contains {
                        // Distinct source identifiers mark independently recorded events.
                        let existingID = $0.externalID ?? (field.externalId?.hasPrefix("littlebabylog:") == true ? $0.nativeRecordID : nil)
                        return (field.externalId == nil || existingID == nil || existingID == field.externalId)
                            && samePayload($0, start: start, field: field)
                    }
            }
            if candidate && !includeCandidates.contains(row.line) {
                return PlannedImport(line: row.line, action: .skipCandidate, problems: row.problems, babyID: babyID)
            }
            if let external { externalIDs.insert(external) }
            var rightSeconds = field.rightSeconds
            if kind == .breastfeed, field.leftSeconds + rightSeconds == 0, let end = field.end {
                rightSeconds = max(0, end.timeIntervalSince(start))
            }
            let end = kind == .breastfeed
                ? field.end.map { _ in start.addingTimeInterval(field.leftSeconds + rightSeconds) }
                : field.end
            indexed[EventKey(babyID: babyID, kind: kind.rawValue, second: bucket), default: []].append(
                KnownEvent(babyID: babyID, externalID: field.externalId, kind: kind, start: start,
                           amountML: field.amountML ?? 0, bottleContent: field.bottleContent ?? .formula,
                           diaper: field.diaper, food: field.food, medicine: field.medicine, dose: field.dose,
                           end: end, leftSeconds: field.leftSeconds, rightSeconds: rightSeconds,
                           pumpedLeftML: field.pumpedLeftML, pumpedRightML: field.pumpedRightML,
                           weightKg: field.weightKg, lengthCm: field.lengthCm, headCm: field.headCm, notes: field.notes,
                           temperatureC: field.temperatureC, activityName: field.activityName)
            )
            return PlannedImport(line: row.line, action: .insert, problems: row.problems, babyID: babyID)
        }
    }

    // MARK: Parsing

    private static func parseJSON(_ text: String) -> ImportFile {
        guard let data = text.data(using: .utf8),
              let object = try? JSONSerialization.jsonObject(with: data) as? [String: Any] else {
            return ImportFile(rows: [], fileProblems: [.unsupportedVersion])
        }
        guard (object["schema"] as? String) == schema, (object["schemaVersion"] as? Int) == version else {
            return ImportFile(rows: [], fileProblems: [.unsupportedVersion])
        }
        guard let rows = object["rows"] as? [[String: Any]] else {
            return ImportFile(rows: [], fileProblems: [.missingHeader])
        }
        let dates = DateReader()
        return ImportFile(rows: rows.enumerated().map { index, row in
            parseFields(row, line: index + 1, dates: dates)
        }, fileProblems: [])
    }

    private static func parseCSV(_ text: String) -> ImportFile {
        var lines = splitLines(text)
        if lines.first?.trimmingCharacters(in: .whitespaces) == "# littlebabylog.import 1" {
            lines.removeFirst()
        } else if lines.first?.hasPrefix("#") == true {
            return ImportFile(rows: [], fileProblems: [.unsupportedVersion])
        }
        guard let headerLine = lines.first else { return ImportFile(rows: [], fileProblems: [.missingHeader]) }
        let header = parseCSVLine(headerLine)
        if matchesAppExport(header) {
            return parseAppExport(lines.dropFirst(), header: header)
        }
        guard matchesStandardCSV(header) else { return ImportFile(rows: [], fileProblems: [.missingHeader]) }
        let dates = DateReader()
        let records = lines.dropFirst().enumerated().compactMap { offset, line -> ImportRow? in
            if line.trimmingCharacters(in: .whitespaces).isEmpty { return nil }
            let cells = parseCSVLine(line)
            var dict: [String: String] = [:]
            for (index, name) in header.enumerated() where index < cells.count {
                dict[name] = cells[index]
            }
            return parseFields(dict.mapValues { $0 as Any }, line: offset + 2, dates: dates)
        }
        return ImportFile(rows: records, fileProblems: [])
    }

    static func matchesAppExport(_ header: [String]) -> Bool {
        header == CSVExporter.columns || header == CSVExporter.vaccineColumns || header == CSVExporter.identityColumns
            || header == CSVExporter.measurementColumns || header == CSVExporter.legacyColumns
    }

    static func matchesStandardCSV(_ header: [String]) -> Bool {
        let keys = Set(header)
        return keys.count == header.count && (keys == Set(columns) || keys == Set(legacyColumns))
    }

    /// Current exports carry baby/record IDs. Older headers remain name/payload-based.
    /// This format contains records, not complete device backups.
    private static func parseAppExport(_ rows: ArraySlice<String>, header: [String]) -> ImportFile {
        let dates = DateReader()
        let records = rows.enumerated().compactMap { offset, line -> ImportRow? in
            if line.trimmingCharacters(in: .whitespaces).isEmpty { return nil }
            let cells = parseCSVLine(line)
            func cell(_ index: Int) -> String { cells.indices.contains(index) ? cells[index] : "" }
            let kind = EventKind.allCases.first { $0.title == cell(1) }
            var fields: [String: Any] = [
                "babyName": cell(0), "kind": kind?.rawValue ?? cell(1),
                "start": cell(2), "end": cell(3), "amountML": cell(7),
                "bottleContent": BottleContent.allCases.first { $0.title == cell(8) }?.rawValue ?? cell(8),
                "food": cell(9), "diaper": DiaperKind.allCases.first { $0.title == cell(10) }?.rawValue ?? cell(10),
                "pumpedLeftML": cell(11), "pumpedRightML": cell(12),
                "weightKg": cell(13), "lengthCm": cell(14), "headCm": cell(15),
                "medicine": cell(16), "dose": cell(17), "notes": cell(18),
                "temperatureC": cell(19), "activityName": cell(20),
            ]
            if header == CSVExporter.columns || header == CSVExporter.vaccineColumns { fields["vaccineDoseID"] = cell(23) }
            if header == CSVExporter.columns || header == CSVExporter.vaccineColumns || header == CSVExporter.identityColumns {
                fields["babyId"] = cell(21)
                fields["externalId"] = cell(22)
            }
            // Undo the export's spreadsheet cell guard only for the app's own columns.
            for key in ["babyName", "food", "medicine", "dose", "notes", "activityName", "externalId", "vaccineDoseID"] {
                if let value = fields[key] as? String, value.first == "'" {
                    let literal = String(value.dropFirst())
                    if CSVExporter.guarded(literal) == value { fields[key] = literal }
                }
            }
            for (column, key) in [(5, "leftSeconds"), (6, "rightSeconds")] {
                let value = cell(column).trimmingCharacters(in: .whitespacesAndNewlines)
                fields[key] = Double(value).map { String($0 * 60) } ?? value
            }
            var row = parseFields(fields, line: offset + 2, dates: dates)
            // Restore only an explicit schedule link from the native export. Older files and
            // free-text names never imply a completed dose.
            if row.field.kind == .vaccine {
                if let doseID = fields["vaccineDoseID"] as? String, !doseID.isEmpty {
                    row.field.vaccineDoseID = doseID
                }
            }
            if header == CSVExporter.columns {
                if !cell(24).isEmpty {
                    row.field.solidsDetail = nativeDetail(SolidsDetail.self, cell(24))
                    if row.field.solidsDetail == nil { row.problems.append(.unknownValue("Solids Detail (JSON)")) }
                }
                if !cell(25).isEmpty {
                    row.field.stoolDetail = nativeDetail(StoolDetail.self, cell(25))
                    if row.field.stoolDetail?.isEmpty != false { row.problems.append(.unknownValue("Stool Detail (JSON)")) }
                }
                if !row.field.hasSafeMeasurements, !cell(24).isEmpty || !cell(25).isEmpty {
                    row.problems.append(.unknownValue("Record detail"))
                }
            }
            return row
        }
        return ImportFile(rows: records, fileProblems: [])
    }

    private static func nativeDetail<T: Decodable>(_ type: T.Type, _ text: String) -> T? {
        guard text.first == "{", text.utf8.count <= 524_288 else { return nil }
        return try? JSONDecoder().decode(type, from: Data(text.utf8))
    }

    private static func parseFields(_ raw: [String: Any], line: Int, dates: DateReader) -> ImportRow {
        var field = ImportField()
        var problems: [ImportProblem] = []
        let rowVersion = string(raw["schemaVersion"])
        if !rowVersion.isEmpty && rowVersion != String(version) { problems.append(.unsupportedVersion) }
        field.babyName = string(raw["babyName"])
        field.babyId = UUID(uuidString: string(raw["babyId"]))
        let external = string(raw["externalId"])
        field.externalId = external.isEmpty ? nil : external
        let kindText = string(raw["kind"])
        if let kind = EventKind(rawValue: kindText) {
            field.kind = kind
        } else {
            problems.append(.unknownKind(kindText))
        }
        if let start = dates.read(raw["start"]) {
            field.start = start
        } else if string(raw["start"]).isEmpty {
            problems.append(.missingStart)
        } else {
            problems.append(.badDate)
        }
        if !string(raw["end"]).isEmpty {
            if let end = dates.read(raw["end"]) {
                field.end = end
            } else {
                problems.append(.badDate)
            }
        }
        if let start = field.start, let end = field.end, end < start {
            problems.append(.endBeforeStart)
        }
        let unit = string(raw["amountUnit"]).isEmpty ? "ml" : string(raw["amountUnit"])
        if !string(raw["amountML"]).isEmpty {
            if let amount = Double(string(raw["amountML"])), amount.isFinite {
                switch unit {
                case "ml": field.amountML = amount
                case "oz": field.amountML = VolumeUnit.ounces.milliliters(from: amount)
                default: problems.append(.unknownUnit(unit))
                }
                if let ml = field.amountML, !ml.isFinite || ml < 0 || ml > 2000 { problems.append(.amountNeedsReview) }
            } else {
                problems.append(.unknownValue(string(raw["amountML"])))
            }
        } else if field.kind == .bottle || field.kind == .water {
            problems.append(.missingAmount)
        }
        if !string(raw["bottleContent"]).isEmpty {
            if let content = BottleContent(rawValue: string(raw["bottleContent"])) {
                field.bottleContent = content
            } else {
                problems.append(.unknownValue(string(raw["bottleContent"])))
            }
        }
        func number(_ key: String) -> Double {
            let value = string(raw[key])
            guard !value.isEmpty else { return 0 }
            // A broad storage/formatter limit, not a medical plausibility threshold.
            guard let number = Double(value), number.isFinite, (0...1_000_000_000).contains(number) else {
                problems.append(.unknownValue("\(key): \(value)"))
                return 0
            }
            return number
        }
        field.leftSeconds = number("leftSeconds")
        field.rightSeconds = number("rightSeconds")
        if !string(raw["diaper"]).isEmpty {
            if let diaper = DiaperKind(rawValue: string(raw["diaper"])) {
                field.diaper = diaper
            } else {
                problems.append(.unknownValue(string(raw["diaper"])))
            }
        } else if field.kind == .diaper {
            problems.append(.missingDiaper)
        }
        field.food = string(raw["food"])
        field.pumpedLeftML = number("pumpedLeftML")
        field.pumpedRightML = number("pumpedRightML")
        field.weightKg = number("weightKg")
        field.lengthCm = number("lengthCm")
        field.headCm = number("headCm")
        field.medicine = string(raw["medicine"])
        field.dose = string(raw["dose"])
        field.notes = raw["notes"] as? String ?? string(raw["notes"])
        field.temperatureC = number("temperatureC")
        field.activityName = string(raw["activityName"])
        if field.kind == .temperature && !(20...50).contains(field.temperatureC) {
            problems.append(.unknownValue("temperatureC"))
        }
        if field.kind == .water, let amount = field.amountML, amount <= 0 { problems.append(.amountNeedsReview) }
        if [.supplement, .vaccine, .custom].contains(where: { $0 == field.kind }), field.activityName.isEmpty {
            problems.append(.unknownValue("activityName"))
        }
        if field.kind == .memo && field.notes.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty {
            problems.append(.unknownValue("notes"))
        }
        return ImportRow(line: line, field: field, problems: problems)
    }

    private static func string(_ value: Any?) -> String {
        if let text = value as? String { return text.trimmingCharacters(in: .whitespacesAndNewlines) }
        if let number = value as? NSNumber { return number.stringValue }
        return ""
    }

    private struct DateReader {
        private let whole = ISO8601DateFormatter()
        private let fractional = ISO8601DateFormatter()

        init() {
            whole.formatOptions = [.withInternetDateTime, .withColonSeparatorInTimeZone]
            fractional.formatOptions = whole.formatOptions.union(.withFractionalSeconds)
        }

        func read(_ value: Any?) -> Date? {
            let text = StandardImporter.string(value)
            guard !text.isEmpty else { return nil }
            return whole.date(from: text) ?? fractional.date(from: text)
        }
    }

    private struct ExternalKey: Hashable {
        var babyID: UUID
        var value: String
    }

    private struct EventKey: Hashable {
        var babyID: UUID
        var kind: String
        var second: Double
    }

    private static func second(_ date: Date) -> Double {
        date.timeIntervalSinceReferenceDate.rounded(.down)
    }

    private static func normalizedName(_ name: String) -> String {
        name.trimmingCharacters(in: .whitespacesAndNewlines).lowercased()
    }

    private static func samePayload(_ event: KnownEvent, start: Date, field: ImportField) -> Bool {
        guard abs(event.start.timeIntervalSince(start)) < 1,
              event.notes.trimmingCharacters(in: .whitespacesAndNewlines)
                == field.notes.trimmingCharacters(in: .whitespacesAndNewlines) else { return false }
        func sameEnd(_ a: Date?, _ b: Date?) -> Bool {
            switch (a, b) {
            case (nil, nil): return true
            case let (a?, b?): return abs(a.timeIntervalSince(b)) < 1
            default: return false
            }
        }
        func close(_ a: Double, _ b: Double) -> Bool { abs(a - b) < 0.01 }
        switch event.kind {
        case .bottle:
            return close(event.amountML, field.amountML ?? 0)
                && (event.bottleContent ?? .formula) == (field.bottleContent ?? .formula)
        case .diaper:
            return event.diaper == field.diaper
        case .solids:
            return event.food == field.food
        case .medicine:
            return event.medicine == field.medicine && event.dose == field.dose
        case .water:
            return close(event.amountML, field.amountML ?? 0)
        case .temperature:
            return close(event.temperatureC, field.temperatureC)
        case .supplement, .vaccine:
            return event.activityName == field.activityName
        case .memo:
            return true // compared in the common notes check
        case .bath, .outing, .custom:
            return event.activityName == field.activityName && sameEnd(event.end, field.end)
        case .sleep:
            return sameEnd(event.end, field.end)
        case .breastfeed:
            let right = field.leftSeconds + field.rightSeconds == 0
                ? field.end.map { max(0, $0.timeIntervalSince(start)) } ?? 0
                : field.rightSeconds
            return close(event.leftSeconds, field.leftSeconds)
                && close(event.rightSeconds, right)
                && sameEnd(event.end, field.end.map { _ in start.addingTimeInterval(field.leftSeconds + right) })
        case .pump:
            return sameEnd(event.end, field.end) && close(event.pumpedLeftML, field.pumpedLeftML)
                && close(event.pumpedRightML, field.pumpedRightML)
        case .growth:
            return close(event.weightKg, field.weightKg) && close(event.lengthCm, field.lengthCm)
                && close(event.headCm, field.headCm)
        }
    }

    private static func splitLines(_ text: String) -> [String] {
        var lines: [String] = []
        var current = ""
        var quoted = false
        var atFieldStart = true
        var index = text.startIndex
        while index < text.endIndex {
            let character = text[index]
            let next = text.index(after: index)
            if character == "\"" {
                current.append(character)
                if quoted {
                    if next < text.endIndex, text[next] == "\"" {
                        current.append(text[next])
                        index = text.index(after: next)
                        continue
                    }
                    quoted = false
                } else if atFieldStart {
                    quoted = true
                }
                atFieldStart = false
            } else if !quoted && (character == "\n" || character == "\r" || character == "\r\n") {
                lines.append(current)
                current = ""
                atFieldStart = true
                if character == "\r", next < text.endIndex, text[next] == "\n" {
                    index = text.index(after: next)
                    continue
                }
            } else {
                current.append(character)
                atFieldStart = (!quoted && character == ",")
            }
            index = next
        }
        if !current.isEmpty { lines.append(current) }
        return lines
    }

    private static func parseCSVLine(_ line: String) -> [String] {
        var cells: [String] = []
        var current = ""
        var quoted = false
        var iterator = line.makeIterator()
        while let character = iterator.next() {
            if character == "\"" {
                if quoted {
                    if let peek = iterator.next() {
                        if peek == "\"" {
                            current.append("\"")
                        } else {
                            quoted = false
                            if peek == "," {
                                cells.append(current)
                                current = ""
                            } else {
                                current.append(peek)
                            }
                        }
                    } else {
                        quoted = false
                    }
                } else if current.isEmpty {
                    quoted = true
                } else {
                    current.append("\"")
                }
            } else if character == "," && !quoted {
                cells.append(current)
                current = ""
            } else {
                current.append(character)
            }
        }
        cells.append(current)
        return cells
    }
}
