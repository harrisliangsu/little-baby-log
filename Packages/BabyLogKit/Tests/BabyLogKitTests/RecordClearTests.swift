import CoreData
import Foundation
import Testing
@testable import BabyLogKit

@MainActor
struct RecordClearTests {
    // Each test uses a new synthetic /dev/null SQLite store, never a device store or cloud container.
    @Test func previewWithoutConfirmAndEmptySelectionNeverMutate() async throws {
        let (store, context) = TestSupport.makeContext()
        let baby = Baby.create(name: "Test A", birthDate: .now, in: context)
        _ = LogEvent.create(kind: .vaccine, for: baby, in: context)
        _ = LogEvent.create(kind: .sleep, for: baby, in: context)
        try context.save()
        let preview = try await RecordClear.preview(babyID: baby.objectID, in: store)
        #expect(preview.babyName == "Test A")
        #expect(preview.total == 2)
        #expect(preview.count(.kind(.sleep)) == 1)
        // A canceled confirmation just discards the preview; even an accidental empty commit is rejected.
        do {
            try await RecordClear.apply(preview, scope: .groups([]), in: store)
            Issue.record("An empty selection must be rejected")
        } catch RecordClear.Failure.invalidSelection {}
        let after = try await RecordClear.preview(babyID: baby.objectID, in: store)
        #expect(after.total == 2)
    }

    @Test func scopePreservesSiblingProfilesOtherKindsAndUnsavedViewEdits() async throws {
        let (store, context) = TestSupport.makeContext()
        // Same names intentionally: deletion must be keyed by persistent baby identity, not display name.
        let a = Baby.create(name: "Sam", birthDate: .now, in: context)
        let b = Baby.create(name: "Sam", birthDate: .now, in: context)
        _ = LogEvent.create(kind: .bottle, for: a, in: context) // nil: legacy formula default
        let milk = LogEvent.create(kind: .bottle, for: a, in: context)
        milk.bottleContent = .breastMilk
        let unknown = LogEvent.create(kind: .memo, for: a, in: context)
        unknown.kindRaw = "future-kind"
        _ = LogEvent.create(kind: .bottle, for: b, in: context)
        let reminderLikeNote = LogEvent.create(kind: .memo, for: b, in: context)
        reminderLikeNote.notes = "keep me"
        try context.save()
        b.name = "Unsaved edit"
        let before = try await RecordClear.preview(babyID: a.objectID, in: store)
        #expect(before.count(.kind(.bottle)) == 1)
        #expect(before.count(.expressedMilk) == 1)
        #expect(before.count(.unrecognized) == 1)
        let removed = try await RecordClear.apply(before, scope: .groups([.kind(.bottle)]), in: store)
        #expect(removed == 1)
        let fresh = try await RecordClear.preview(babyID: a.objectID, in: store)
        #expect(fresh.count(.expressedMilk) == 1)
        #expect(fresh.count(.unrecognized) == 1)
        let rest = try await RecordClear.apply(fresh, scope: .all, in: store)
        #expect(rest == 2)
        let empty = try await RecordClear.preview(babyID: a.objectID, in: store)
        #expect(empty.total == 0)
        let sibling = try await RecordClear.preview(babyID: b.objectID, in: store)
        #expect(sibling.babyName == "Sam")
        #expect(sibling.total == 2)
        let profileCount = try context.performIsolatedWrite { writer in try writer.count(for: Baby.fetchRequest()) }
        #expect(profileCount == 2)
        #expect(context.hasChanges)
    }

    @Test func newTypeAfterAllPreviewRefusesToDeleteAnything() async throws {
        let (store, context) = TestSupport.makeContext()
        let baby = Baby.create(name: "Test", birthDate: .now, in: context)
        _ = LogEvent.create(kind: .diaper, for: baby, in: context)
        try context.save()
        let before = try await RecordClear.preview(babyID: baby.objectID, in: store)
        _ = LogEvent.create(kind: .growth, for: baby, in: context)
        try context.save()
        do {
            try await RecordClear.apply(before, scope: .all, in: store)
            Issue.record("A stale 'all' must require another preview")
        } catch RecordClear.Failure.stalePreview {}
        let after = try await RecordClear.preview(babyID: baby.objectID, in: store)
        #expect(after.total == 2)
    }

    @Test func replacedRowWithSameCountAndUUIDIsNotTheConfirmedRow() async throws {
        let (store, context) = TestSupport.makeContext()
        let baby = Baby.create(name: "Test", birthDate: .now, in: context)
        let first = LogEvent.create(kind: .medicine, for: baby, in: context)
        let uuid = first.uuid
        try context.save()
        let before = try await RecordClear.preview(babyID: baby.objectID, in: store)
        context.delete(first)
        let second = LogEvent.create(kind: .medicine, for: baby, in: context)
        second.uuid = uuid
        try context.save()
        do {
            try await RecordClear.apply(before, scope: .groups([.kind(.medicine)]), in: store)
            Issue.record("Equal count and UUID cannot stand in for row identity")
        } catch RecordClear.Failure.stalePreview {}
        let after = try await RecordClear.preview(babyID: baby.objectID, in: store)
        #expect(after.count(.kind(.medicine)) == 1)
    }

    @Test func rebuildCleanLocalStorePreservesSurvivingRowsAndDropsDeleteHistory() async throws {
        let dir = FileManager.default.temporaryDirectory.appendingPathComponent("clear-rebuild-\(UUID().uuidString)", isDirectory: true)
        try FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: dir) }

        let aUUID: UUID
        let bUUID: UUID
        do {
            let store = PersistenceController(storeDirectory: dir, cloudSyncEnabled: false)
            #expect(store.loadError == nil)
            let context = store.viewContext
            let a = Baby.create(name: "ClearMe", birthDate: .now, in: context)
            let b = Baby.create(name: "KeepMe", birthDate: .now, in: context)
            aUUID = try #require(a.uuid)
            bUUID = try #require(b.uuid)
            _ = LogEvent.create(kind: .bottle, for: a, in: context)
            let kept = LogEvent.create(kind: .memo, for: b, in: context)
            kept.notes = "survives rebuild"
            try context.save()

            let preview = try await RecordClear.preview(babyID: a.objectID, in: store)
            #expect(preview.total == 1)
            let removed = try await RecordClear.apply(preview, scope: .all, in: store)
            #expect(removed == 1)
            #expect(store.closeStores())
        }

        try RecordClear.rebuildCleanLocalStore(at: dir.appendingPathComponent("private.sqlite"))

        let reopened = PersistenceController(storeDirectory: dir, cloudSyncEnabled: false)
        defer { _ = reopened.closeStores() }
        #expect(reopened.loadError == nil)

        let babies = try reopened.viewContext.fetch(Baby.fetchRequest())
        #expect(babies.count == 2)
        let babyA = try #require(babies.first { $0.uuid == aUUID })
        let babyB = try #require(babies.first { $0.uuid == bUUID })
        #expect(try reopened.viewContext.fetch(LogEvent.requestAll(baby: babyA)).isEmpty)
        let eventsB = try reopened.viewContext.fetch(LogEvent.requestAll(baby: babyB))
        #expect(eventsB.count == 1)
        #expect(eventsB[0].notes == "survives rebuild")

        let historyRequest = NSPersistentHistoryChangeRequest.fetchHistory(after: Date.distantPast)
        let historyResult = try reopened.viewContext.execute(historyRequest) as? NSPersistentHistoryResult
        let transactions = historyResult?.result as? [NSPersistentHistoryTransaction] ?? []
        let hasDeleteChanges = transactions.contains { tx in
            (tx.changes ?? []).contains { $0.changeType == .delete }
        }
        #expect(!hasDeleteChanges)
    }
}
