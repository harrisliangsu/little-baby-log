import Foundation
import Testing
@testable import BabyLogKit

struct AIChatHistoryTests {
    private func fixture() -> (URL, AIChatHistoryFiles) {
        let dir = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString, isDirectory: true)
        return (dir, AIChatHistoryFiles(directory: dir))
    }

    @Test func reopeningResumesSelectionAndPreservesOnlyTheLocalTranscript() throws {
        let (dir, files) = fixture()
        defer { try? FileManager.default.removeItem(at: dir) }
        let baby = UUID()
        var history = try files.load(for: baby)
        let first = history.activeID
        var thread = history.active
        let local = AIChatMessage(role: .assistant, text: "local count: 2", delivery: .sent, isLocalOnly: true)
        thread.messages.append(local)
        let accepted = history.update(thread)
        #expect(accepted)
        history.rename(first, to: "Morning")
        history.create()
        var second = history.active
        let prompt = AIChatMessage(text: "new question", delivery: .sending)
        second.messages = [prompt]
        _ = history.update(second)
        try files.save(history)
        var relaunched = try AIChatHistoryFiles(directory: dir).load(for: baby)
        #expect(relaunched.activeID == second.id)
        #expect(relaunched.active.messages.first?.delivery == .cancelled)
        #expect(!relaunched.isSending(message: prompt.id, session: second.id))
        relaunched.select(first)
        #expect(relaunched.active.customTitle == "Morning")
        #expect(relaunched.active.messages == [local])
        relaunched.remove(second.id)
        try files.save(relaunched)
        let afterDelete = try files.load(for: baby)
        #expect(afterDelete.sessions.count == 1 && afterDelete.activeID == first)
    }

    @Test func staleWritesAfterSwitchOrDeletionCannotAffectCurrentSession() {
        let id = UUID()
        var history = AIChatHistory(babyID: id)
        var old = history.active
        let pending = AIChatMessage(text: "waiting", delivery: .sending)
        old.messages.append(pending)
        _ = history.update(old)
        history.create()
        let next = history.activeID
        #expect(next != old.id)
        let staleAccepted = history.update(old)
        #expect(!staleAccepted)
        #expect(history.active.messages.isEmpty)
        history.select(old.id)
        #expect(!history.isSending(message: pending.id, session: old.id))
        #expect(history.active.messages.first?.delivery == .cancelled)
        history.remove(old.id)
        let afterDelete = history.update(old)
        #expect(!afterDelete)
        #expect(history.active.messages.isEmpty)
        let other = AIChatThread(id: history.activeID, babyID: UUID())
        let crossBaby = history.update(other)
        #expect(!crossBaby)
    }

    @Test func archivesAndDeletionAreScopedEvenWhenProfilesHaveTheSameDisplayName() throws {
        let (dir, files) = fixture()
        defer { try? FileManager.default.removeItem(at: dir) }
        let a = UUID(), b = UUID()
        let before = try files.load(for: a)
        #expect(before.sessions.count == 1)
        var histories: [AIChatHistory] = []
        for (id, text) in [(a, "first"), (b, "second")] {
            var h = AIChatHistory(babyID: id)
            var t = h.active
            t.messages.append(AIChatMessage(text: text, delivery: .sent))
            _ = h.update(t)
            try files.save(h)
            histories.append(h)
        }
        try files.remove(for: a)
        let deleted = try files.load(for: a)
        let untouched = try files.load(for: b)
        #expect(deleted.active.messages.isEmpty)
        #expect(untouched == histories[1])
        let corrupt = dir.appendingPathComponent(a.uuidString + ".json")
        try Data("invalid".utf8).write(to: corrupt)
        #expect(throws: (any Error).self) { try files.load(for: a) }
        let preserved = try Data(contentsOf: corrupt)
        #expect(preserved == Data("invalid".utf8))
        // A syntactically correct file with another baby's identity is rejected as well.
        try Data(contentsOf: dir.appendingPathComponent(b.uuidString + ".json")).write(to: corrupt)
        #expect(throws: (any Error).self) { try files.load(for: a) }
    }

    @Test func noPendingRecordCardsReturnFromDisk() throws {
        let id = UUID(), date = Date(timeIntervalSinceReferenceDate: 100)
        var history = AIChatHistory(babyID: id)
        var t = history.active
        let card = VoiceItemDraft(id: UUID(), kind: .bottle, start: date, amountML: 90, durationMinutes: nil,
                                  diaper: nil, bottle: .formula, side: nil, food: nil, medicine: nil,
                                  assignedBabyName: "OnlyInCard", conflictsWithCurrentBaby: false,
                                  uncertain: [], candidateNames: [])
        t.messages.append(AIChatMessage(text: "90 mL", delivery: .sent, records: [card]))
        _ = history.update(t)
        let encoded = try JSONEncoder().encode(history)
        let raw = String(decoding: encoded, as: UTF8.self)
        #expect(!raw.contains("OnlyInCard"))
        let decoded = try JSONDecoder().decode(AIChatHistory.self, from: encoded)
        #expect(decoded.active.messages.first?.records.isEmpty == true)
        #expect(decoded.active.messages.first?.delivery == .sent)
    }
}
