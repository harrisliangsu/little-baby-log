import CoreData
import Foundation
import Testing
@testable import BabyLogKit

@MainActor
struct ImportMergePreviewTests {
    private func incoming(_ rows: [[String: String]]) throws -> ImportFile {
        let data = try JSONSerialization.data(withJSONObject: [
            "schema": StandardImporter.schema, "schemaVersion": 1, "rows": rows
        ])
        guard case .schema(let file) = ImportIntake.openOrdinary(data: data, filename: "fixture.json") else {
            throw ImportMergeError.previewChanged
        }
        return file
    }

    @Test func previewIsReadOnlyAndMergeOnlyAddsApprovedRows() throws {
        let (_, context) = TestSupport.makeContext()
        let start = TestSupport.utc(2025, 6, 1)
        let a = Baby.create(name: "A", birthDate: start, in: context)
        let b = Baby.create(name: "B", birthDate: start, in: context)
        let aID = try #require(a.uuid), bID = try #require(b.uuid)
        let local = LogEvent.create(kind: .water, for: a, start: start, in: context)
        local.externalID = "known"; local.amountML = 50
        let other = LogEvent.create(kind: .water, for: b, start: start, in: context)
        other.externalID = "a-2"; other.amountML = 90
        try context.save()
        let file = try incoming([
            ["babyName":"A", "kind":"water", "start":"2025-06-01T00:00:00Z", "amountML":"70", "externalId":"known"],
            ["babyName":"A", "kind":"water", "start":"2025-06-02T00:00:00Z", "amountML":"30", "externalId":"a-2"],
            ["babyName":"A", "kind":"water", "start":"2025-06-02T00:00:00Z", "amountML":"30", "externalId":"a-3"],
            ["babyName":"A", "kind":"sleep", "start":"2025-06-03T23:00:00Z", "end":"2025-06-04T01:00:00Z"],
            ["babyName":"A", "kind":"water", "start":"invalid", "amountML":"10"],
            ["babyName":"C", "kind":"water", "start":"2025-06-02T00:00:00Z", "amountML":"10"]
        ])
        let profiles = [KnownBaby(id: aID, name: "A"), KnownBaby(id: bID, name: "B")]
        let plan = StandardImporter.plan(file: file, babies: profiles, events: try ImportCommit.knownEvents(for: [aID], in: context))
        let summary = ImportMergePreview(file: file, plan: plan)
        #expect(summary.actions == [.insert: 3, .skipIdempotent: 1, .unmappedBaby: 1, .blocked: 1])
        #expect(summary.targets[aID]?.byKind == [.water: 2, .sleep: 1])
        let range = TestSupport.utc(2025, 6, 2)...TestSupport.utc(2025, 6, 4, 1)
        #expect(summary.targets[aID]?.dateRange == range)
        #expect(summary.targets[bID] == nil)
        #expect(try context.fetch(LogEvent.fetchRequest()).count == 2)
        #expect(!context.hasChanges)

        let result = try ImportCommit.apply(file: file, plan: plan, babies: [aID:a, bID:b], in: context)
        #expect(result.inserted == 3)
        #expect(result.skipped == 3)
        #expect(local.amountML == 50 && other.amountML == 90)
        #expect(try context.fetch(LogEvent.requestAll(baby: b)).count == 1)
        let refreshed = try ImportCommit.knownEvents(for: [aID], in: context)
        let again = StandardImporter.plan(file: file, babies: profiles, events: refreshed)
        let actions = again.map(\.action)
        #expect(!actions.contains(.insert))
        #expect(actions.contains(.skipCandidate)) // legacy sleep row without a source ID
        do {
            _ = try ImportCommit.apply(file: file, plan: plan, babies: [aID:a, bID:b], in: context)
            Issue.record("A stale confirmation must not write")
        } catch ImportMergeError.previewChanged {}
        #expect(try context.fetch(LogEvent.fetchRequest()).count == 5)
    }

    @Test func csvIdentitySurvivesEditsAndPreservesIdenticalIndependentEvents() throws {
        let (_, source) = TestSupport.makeContext()
        let time = TestSupport.utc(2025, 6, 1)
        let baby = Baby.create(name: "Same", birthDate: time, in: source)
        let first = LogEvent.create(kind: .water, for: baby, start: time, in: source)
        first.amountML = 30
        let second = LogEvent.create(kind: .water, for: baby, start: time, in: source)
        second.amountML = 30
        try source.save()
        let data = Data(CSVExporter.csv(for: [first, second]).utf8)
        guard case .schema(let file) = ImportIntake.openOrdinary(data: data, filename: "book.csv") else {
            Issue.record("The app CSV should open the import preview"); return
        }
        let id = try #require(baby.uuid)
        first.amountML = 80
        try source.save()
        let known = [KnownBaby(id: id, name: "Same")]
        let events = try ImportCommit.knownEvents(for: [id], in: source)
        let duplicate = StandardImporter.plan(file: file, babies: known, events: events)
        #expect(duplicate.map(\.action) == [.skipIdempotent, .skipIdempotent])
        let empty = StandardImporter.plan(file: file, babies: known, events: [])
        #expect(empty.map(\.action) == [.insert, .insert])
        let ids = Set(file.rows.compactMap(\.field.externalId))
        #expect(ids.count == 2)
    }

    @Test func csvAfterClearingPreservesIndividualFoodsWaterAndStoolDetails() throws {
        let (_, context) = TestSupport.makeContext()
        let start = TestSupport.utc(2025, 6, 1)
        let baby = Baby.create(name: "A", birthDate: start, in: context)
        let id = try #require(baby.uuid)
        let meal = SolidsDetail(items: [SolidsFood(name: "Rice, cereal", spoons: 2),
                                        SolidsFood(name: "Pear", spoons: 1.5)], waterML: 20)
        let stool = StoolDetail(amount: .small, texture: .formed, shade: .yellow)
        let solids = LogEvent.create(kind: .solids, for: baby, start: start, in: context)
        var foodDraft = EventDraft(kind: .solids, now: start)
        foodDraft.solids = meal
        foodDraft.apply(to: solids, now: start)
        let diaperStart = start.addingTimeInterval(3600)
        let diaper = LogEvent.create(kind: .diaper, for: baby, start: diaperStart, in: context)
        diaper.diaperKind = .dirty
        diaper.stoolDetail = stool
        try context.save()
        let ids = Set([solids.uuid, diaper.uuid].compactMap { $0 }.map(CSVExporter.recordID))
        let csv = Data(CSVExporter.csv(for: [solids, diaper]).utf8)
        guard case .schema(let file) = ImportIntake.openOrdinary(data: csv, filename: "records.csv") else {
            Issue.record("Native CSV must open the import preview"); return
        }
        #expect(file.rows.allSatisfy { $0.problems.isEmpty })
        #expect(file.rows[0].field.solidsDetail == meal)
        #expect(file.rows[1].field.stoolDetail == stool)

        context.delete(solids)
        context.delete(diaper)
        try context.save()
        let profiles = [KnownBaby(id: id, name: "A")]
        let plan = StandardImporter.plan(file: file, babies: profiles, events: [])
        #expect(plan.map(\.action) == [.insert, .insert])
        #expect(try context.fetch(LogEvent.requestAll(baby: baby)).isEmpty)
        let result = try ImportCommit.apply(file: file, plan: plan, babies: [id: baby], in: context)
        #expect(result.inserted == 2)
        let restored = try context.fetch(LogEvent.requestAll(baby: baby))
        let restoredSolids = try #require(restored.first { $0.kind == .solids })
        let restoredDiaper = try #require(restored.first { $0.kind == .diaper })
        #expect(SolidsDetail.reading(foodName: restoredSolids.foodName, json: restoredSolids.solidsDetail) == meal)
        #expect(restoredDiaper.stoolDetail == stool)
        #expect(Set(restored.compactMap(\.externalID)) == ids)
        let duplicate = StandardImporter.plan(file: file, babies: profiles,
                                              events: try ImportCommit.knownEvents(for: [id], in: context))
        #expect(duplicate.map(\.action) == [.skipIdempotent, .skipIdempotent])
    }

    @Test func nativeHeaderBeforeFoodAndStoolDetailsStillWorks() {
        let csv = CSVExporter.vaccineColumns.joined(separator: ",")
        guard case .schema(let file) = ImportIntake.openOrdinary(data: Data(csv.utf8), filename: "vaccine.csv") else {
            Issue.record("Previous vaccine CSV must remain readable"); return
        }
        #expect(file.fileProblems.isEmpty)
    }

    @Test func sameNameSourceBabiesNeverCollapseIntoOneTarget() throws {
        let local = KnownBaby(id: UUID(), name: "Same")
        let fields = ["babyName":"Same", "kind":"memo", "start":"2025-06-01T00:00:00Z", "notes":"note"]
        let a = fields.merging(["babyId":UUID().uuidString]) { _, new in new }
        let b = fields.merging(["babyId":UUID().uuidString]) { _, new in new }
        let file = try incoming([a,b])
        let unmapped = StandardImporter.plan(file: file, babies: [local], events: [])
        #expect(unmapped.map(\.action) == [.unmappedBaby, .unmappedBaby])
        let assigned = StandardImporter.plan(file: file, babies: [local], events: [],
                                              assign: [StandardImporter.assignmentKey(file.rows[0].field):local.id])
        #expect(assigned.map(\.action) == [.insert, .unmappedBaby])
    }

    @Test func acceptsPreviousMeasurementHeaderWithoutIdentityColumns() {
        let csv = CSVExporter.measurementColumns.joined(separator: ",")
        guard case .schema(let file) = ImportIntake.openOrdinary(data: Data(csv.utf8), filename: "previous.csv") else {
            Issue.record("The previous CSV should open the ordinary import preview"); return
        }
        #expect(file.fileProblems.isEmpty)
    }
}
