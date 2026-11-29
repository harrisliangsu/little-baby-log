import CoreData
import Foundation
import Testing
@testable import BabyLogKit

@MainActor
struct IsolatedWriteTests {
    private enum Rejected: Error, Equatable { case test }

    @Test func interruptedWriteLeavesNoGhostRecordOrUnrelatedChangesInStore() throws {
        let (persistence, context) = TestSupport.makeContext()
        let baby = Baby.create(name: "Saved", birthDate: .now, in: context)
        try context.save()
        let babyID = baby.objectID
        baby.name = "Unrelated unsaved edit"
        #expect(throws: Rejected.test) {
            try context.performIsolatedWrite { writer -> Void in
                let owner = try writer.savedRecord(babyID, as: Baby.self)
                _ = LogEvent.create(kind: .bottle, for: owner, in: writer)
                throw Rejected.test
            }
        }
        #expect(context.hasChanges)
        #expect(baby.name == "Unrelated unsaved edit")
        let readback = persistence.container.newBackgroundContext()
        let state = try readback.performAndWait {
            let owner = try readback.savedRecord(babyID, as: Baby.self)
            return (owner.displayName, try readback.count(for: LogEvent.fetchRequest()))
        }
        #expect(state.0 == "Saved")
        #expect(state.1 == 0)
    }

    @Test func linkedDeletionKeepsUnrelatedDryDiaper() throws {
        let (persistence, context) = TestSupport.makeContext()
        let baby = Baby.create(name: "Saved", birthDate: .now, in: context)
        let wet = LogEvent.create(kind: .diaper, for: baby, in: context)
        wet.diaperKind = .wet
        WetDiaperLink.sync(event: wet, isNew: true, in: context)
        let manual = LogEvent.create(kind: .diaper, for: baby, in: context)
        manual.diaperKind = .dry
        try context.save()
        let keepID = manual.objectID
        try WetDiaperLink.deleteRecords([wet.objectID], in: context)
        let readback = persistence.container.newBackgroundContext()
        let remaining = try readback.performAndWait {
            try readback.fetch(LogEvent.fetchRequest()).map(\.objectID)
        }
        #expect(remaining == [keepID])
    }
}
