import CoreData
import Foundation
import Testing
@testable import BabyLogKit

@MainActor
struct DiaperCompanionTests {
    @Test func onlyContextualChoicesAreOfferedAndChangeIsOptOut() {
        var choices = DiaperCompanions()
        #expect(DiaperCompanions.offered(for: .dirty) == [.pee, .change])
        #expect(DiaperCompanions.offered(for: .wet) == [.change])
        #expect(DiaperCompanions.offered(for: .dry) == [.pee, .poop])
        #expect(choices.includes(.change, for: .dirty))
        #expect(choices.includes(.change, for: .wet))
        #expect(!choices.includes(.pee, for: .dirty))
        #expect(!choices.includes(.poop, for: .dry))
        choices.set(.change, included: false, for: .wet)
        #expect(!choices.includes(.change, for: .wet))
        #expect(choices.includes(.change, for: .dirty))
        choices.set(.poop, included: true, for: .dirty)
        #expect(!choices.includes(.poop, for: .dirty))
    }

    @Test func createsIndependentPeeAndLinkedChangeWithoutCopyingStoolOrNotes() throws {
        let (_, context) = TestSupport.makeContext()
        let time = TestSupport.utc(2026, 11, 29, 12)
        let baby = Baby.create(name: "Ada", birthDate: time, in: context)
        let stool = LogEvent.create(kind: .diaper, for: baby, start: time, in: context)
        stool.diaperKind = .dirty
        stool.notes = "only on the primary"
        stool.stoolDetail = StoolDetail(shade: .yellow)
        var choices = DiaperCompanions()
        choices.set(.pee, included: true, for: .dirty)
        try choices.create(for: stool, in: context)
        let all = try context.fetch(LogEvent.fetchRequest())
        #expect(all.count == 3)
        #expect(all.allSatisfy { $0.startDate == time && $0.baby?.uuid == baby.uuid })
        #expect(all.filter { $0 !== stool }.allSatisfy { $0.notes == nil && $0.stoolDetail.isEmpty })
        let stoolID = try #require(stool.uuid)
        #expect(all.first { $0.diaperKind == .dry }?.externalID == WetDiaperLink.key(for: stoolID))
        #expect(all.first { $0.diaperKind == .wet }?.externalID == nil)

        try context.save()
        try WetDiaperLink.deleteRecords([stool.objectID], in: context)
        let remaining = try context.performIsolatedWrite { writer in
            try writer.fetch(LogEvent.fetchRequest()).compactMap(\.diaperKind)
        }
        #expect(remaining == [.wet])
    }

    @Test func editingNeverCreatesAChangeAndExplicitChangeEditDetachesIt() throws {
        let (_, context) = TestSupport.makeContext()
        let time = TestSupport.utc(2026, 11, 29, 12)
        let baby = Baby.create(name: "Ada", birthDate: time, in: context)
        let stool = LogEvent.create(kind: .diaper, for: baby, start: time, in: context)
        stool.diaperKind = .dirty
        try WetDiaperLink.updateExistingChange(for: stool, in: context)
        #expect(try context.fetch(LogEvent.fetchRequest()).count == 1)
        try DiaperCompanions().create(for: stool, in: context)
        let change = try #require(context.fetch(LogEvent.fetchRequest()).first { $0.diaperKind == .dry })
        change.notes = "manually edited"
        try WetDiaperLink.updateExistingChange(for: change, in: context)
        #expect(!WetDiaperLink.isAutomatic(change))
        try context.save()
        try WetDiaperLink.deleteRecords([stool.objectID], in: context)
        let allNotes = try context.performIsolatedWrite { writer in
            try writer.fetch(LogEvent.fetchRequest()).compactMap(\.notes)
        }
        #expect(allNotes == ["manually edited"])
    }
}
