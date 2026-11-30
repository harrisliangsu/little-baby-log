import Foundation
import Testing
@testable import BabyLogKit

struct ScopedDraftQueueTests {
    @Test func lateReplyStaysWithItsOriginalBaby() throws {
        let a = UUID(), b = UUID(), request = UUID()
        var queue = ScopedDraftQueue<String>()
        queue.offer(["A1", "A2"], babyID: a, requestID: request)
        #expect(queue.first(for: b) == nil)
        queue.offer(["B1"], babyID: b, requestID: UUID())
        let first = try #require(queue.first(for: a))
        #expect(first.babyID == a)
        #expect(first.requestID == request)
        queue.finish(first, saved: true)
        queue.finish(first, saved: false) // stale dismissal cannot discard the next draft
        #expect(queue.first(for: a)?.draft == "A2")
        #expect(queue.first(for: b)?.draft == "B1")
    }

    @Test func cancellingDiscardsOnlyDraftsFromThatRequest() throws {
        let baby = UUID(), request = UUID()
        var queue = ScopedDraftQueue<Int>()
        queue.offer([1, 2], babyID: baby, requestID: request)
        queue.offer([3], babyID: baby, requestID: UUID())
        queue.offer([99], babyID: baby, requestID: request)
        queue.finish(try #require(queue.first(for: baby)), saved: false)
        #expect(queue.first(for: baby)?.draft == 3)
    }
}
