import CoreData
import Foundation
import Testing
@testable import BabyLogKit

@MainActor
struct VaccineLinkPersistenceTests {
    @Test func savedLinkSurvivesOrdinaryEditsAndDoesNotAffectOtherTypes() throws {
        let (_, context) = TestSupport.makeContext()
        let now = Date()
        let baby = Baby.create(name: "Fixture", birthDate: now, in: context)
        let vaccine = LogEvent.create(kind: .vaccine, for: baby, start: now, in: context)
        var draft = EventDraft(kind: .vaccine, now: now)
        draft.activityName = "Fixture vaccine"
        draft.vaccineDoseID = "nip.hepb.1"
        draft.apply(to: vaccine)
        try context.save()
        #expect(vaccine.vaccineDoseID == "nip.hepb.1")
        var edited = EventDraft(event: vaccine)
        edited.notes = "Confirmed at the clinic"
        edited.apply(to: vaccine)
        #expect(vaccine.vaccineDoseID == "nip.hepb.1")
        #expect(vaccine.activityName == "Fixture vaccine")
        let imported = LogEvent.create(kind: .vaccine, for: baby, start: now, in: context)
        var unlinked = EventDraft(kind: .vaccine, now: now)
        unlinked.activityName = "Fixture vaccine"
        unlinked.apply(to: imported)
        #expect(imported.vaccineDoseID == nil)
    }

    @Test func nativeCSVRestoresClearedDoseLinkWithoutChangingOtherRecords() async throws {
        let (store, context) = TestSupport.makeContext()
        let birthday = TestSupport.utc(2025, 6, 1)
        let baby = Baby.create(name: "Fixture", birthDate: birthday, in: context)
        let babyID = try #require(baby.uuid)
        let profile = KnownBaby(id: babyID, name: baby.displayName)
        let vaccine = LogEvent.create(kind: .vaccine, for: baby, start: birthday, in: context)
        let sleep = LogEvent.create(kind: .sleep, for: baby, start: birthday, in: context)
        var draft = EventDraft(kind: .vaccine, now: birthday)
        draft.activityName = "Fixture vaccine, dose 1"
        draft.vaccineDoseID = "nip.hepb.1"
        draft.apply(to: vaccine)
        try context.save()
        let native = CSVExporter.csv(for: [vaccine, sleep])
        guard case .schema(let file) = ImportIntake.openOrdinary(data: Data(native.utf8), filename: "fixture.csv") else {
            Issue.record("Native CSV must be accepted by the import preview")
            return
        }
        #expect(file.rows.first { $0.field.kind == .vaccine }?.field.vaccineDoseID == "nip.hepb.1")
        let addedColumns = CSVExporter.columns.count - CSVExporter.identityColumns.count
        let oldExport = native.components(separatedBy: "\r\n").map { line in
            var prefix = line[...]
            for _ in 0..<addedColumns {
                guard let last = prefix.lastIndex(of: ",") else { return line }
                prefix = prefix[..<last]
            }
            return String(prefix)
        }.joined(separator: "\r\n")
        guard case .schema(let oldFile) = ImportIntake.openOrdinary(data: Data(oldExport.utf8),
                                                                   filename: "previous.csv") else {
            Issue.record("CSV without the optional dose column must still import")
            return
        }
        #expect(oldFile.rows.count == 2)
        #expect(oldFile.rows.allSatisfy { $0.field.vaccineDoseID == nil })

        let before = try await RecordClear.preview(babyID: baby.objectID, in: store)
        let deleted = try await RecordClear.apply(before, scope: .groups([.kind(.vaccine)]), in: store)
        #expect(deleted == 1)
        let existing = try ImportCommit.knownEvents(for: [babyID], in: context)
        let plan = StandardImporter.plan(file: file, babies: [profile], events: existing)
        let result = try ImportCommit.apply(file: file, plan: plan, babies: [babyID: baby], in: context)
        #expect(result.inserted == 1 && result.skipped == 1)
        let recordedIDs = try context.performIsolatedWrite { reader in
            Set(try reader.fetch(LogEvent.fetchRequest()).compactMap(\.vaccineDoseID))
        }
        #expect(recordedIDs == ["nip.hepb.1"])
        let options = VaccineRecordOptions.doses(cityName: "杭州", outsideChina: false, birthDate: birthday,
                                                 recordedIDs: recordedIDs, today: birthday)
        let optionIDs = Set(options.map(\.id))
        #expect(!optionIDs.contains("nip.hepb.1"))
        #expect(optionIDs.contains("nip.hepb.2"))
    }

}
