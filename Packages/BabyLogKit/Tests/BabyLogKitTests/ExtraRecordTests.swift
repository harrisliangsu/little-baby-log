import CoreData
import Foundation
import Testing
@testable import BabyLogKit

@MainActor
struct ExtraRecordTests {
    private let start = TestSupport.utc(2025, 6, 5, 9)
    private let newKinds: [EventKind] = [.temperature, .water, .supplement, .vaccine, .memo, .bath, .outing, .custom]

    @Test func allNewKindsPersistAndRoundTripThroughExport() throws {
        let (_, context) = TestSupport.makeContext()
        let baby = Baby.create(name: "Ada", birthDate: start, in: context)
        var rows: [LogEvent] = []
        for (index, kind) in newKinds.enumerated() {
            let time = start.addingTimeInterval(Double(index) * 3_600)
            var draft = EventDraft(kind: kind, now: time)
            switch kind {
            case .temperature: draft.temperatureC = 37.125
            case .water: draft.amountML = 88.721
            case .supplement, .vaccine, .outing, .custom: draft.activityName = "@test, name"
            case .memo: draft.notes = "=test\nA second line"
            default: break
            }
            if kind == .outing { draft.endDate = time.addingTimeInterval(2_100) }
            #expect(draft.validationMessage == nil)
            let row = LogEvent.create(kind: kind, for: baby, start: time, in: context)
            draft.apply(to: row)
            #expect(EventDraft(event: row) == draft)
            rows.append(row)
        }
        try context.save()
        let csv = CSVExporter.csv(for: rows)
        let file = StandardImporter.parse(data: Data(csv.utf8))
        #expect(file.fileProblems.isEmpty)
        #expect(file.rows.allSatisfy { !$0.blocksImport })
        #expect(file.rows.compactMap { $0.field.kind } == newKinds)
        // Round-trip to a fresh store; re-importing into the source should add nothing.
        let (_, destination) = TestSupport.makeContext()
        let target = Baby.create(name: "Ada", birthDate: start, in: destination)
        try destination.save()
        let id = try #require(target.uuid)
        let plan = StandardImporter.plan(file: file, babies: [KnownBaby(id: id, name: "Ada")], events: [], assign: [:])
        let result = try ImportCommit.apply(file: file, plan: plan, babies: [id: target], in: destination)
        #expect(result.inserted == 8)
        let imported = try destination.fetch(LogEvent.requestAll(baby: target)).filter { $0.importBatchID == result.batchID }
        #expect(imported.count == 8)
        for row in rows {
            let restored = try #require(imported.first { $0.kind == row.kind })
            #expect(EventDraft(event: restored) == EventDraft(event: row))
        }
    }

    @Test func manualBathAndOptionalCustomEndDoNotStartTimers() throws {
        let (_, context) = TestSupport.makeContext()
        let baby = Baby.create(name: "Ada", birthDate: start, in: context)
        let bath = LogEvent.create(kind: .bath, for: baby, start: start, in: context)
        EventDraft(kind: .bath, now: start).apply(to: bath)
        let outing = LogEvent.create(kind: .outing, for: baby, start: start, in: context)
        var draft = EventDraft(kind: .outing, now: start)
        draft.endDate = nil
        draft.apply(to: outing)
        let custom = LogEvent.create(kind: .custom, for: baby, start: start, in: context)
        var customDraft = EventDraft(kind: .custom, now: start)
        customDraft.activityName = "Walk"
        customDraft.apply(to: custom)
        let later = start.addingTimeInterval(60)
        #expect(!bath.isRunning && bath.duration(at: later) == 0)
        #expect(outing.isRunning && outing.duration(at: later) == 60)
        #expect(!custom.isRunning && custom.duration(at: later) == 0)
        try context.save()
        let running = try context.fetch(LogEvent.requestRunning(baby: baby))
        #expect(running.map(\.kind) == [.outing])
        draft.endDate = later
        draft.apply(to: outing)
        #expect(!outing.isRunning && outing.duration(at: later) == 60)
    }

    @Test func acceptsBothLegacyCSVHeaders() {
        let export = CSVExporter.legacyColumns.joined(separator: ",")
        let standard = StandardImporter.legacyColumns.joined(separator: ",")
        #expect(StandardImporter.parse(data: Data(export.utf8)).fileProblems.isEmpty)
        #expect(StandardImporter.parse(data: Data(standard.utf8)).fileProblems.isEmpty)
    }

    @Test func missingAndInvalidFieldsDoNotSave() {
        for kind in [EventKind.water, .temperature, .supplement, .vaccine, .memo, .custom] {
            #expect(EventDraft(kind: kind, now: start).validationMessage != nil)
        }
        var temperature = EventDraft(kind: .temperature, now: start)
        temperature.temperatureC = .nan
        #expect(temperature.validationMessage != nil)
        var bath = EventDraft(kind: .bath, now: start)
        bath.endDate = start.addingTimeInterval(-60)
        #expect(bath.validationMessage != nil)
    }
}
