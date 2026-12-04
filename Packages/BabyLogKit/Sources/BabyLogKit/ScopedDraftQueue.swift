import Foundation

/// A delayed reply can enqueue drafts only for its originating baby and request.
public struct ScopedDraftQueue<Draft> {
    public struct Item: Identifiable {
        public let id: UUID
        public let babyID: UUID
        public let requestID: UUID
        public let draft: Draft
    }

    private var entries: [UUID: [Item]] = [:]

    public init() {}

    public func first(for babyID: UUID) -> Item? {
        entries[babyID]?.first
    }

    public mutating func offer(_ drafts: [Draft], babyID: UUID, requestID: UUID) {
        guard !drafts.isEmpty, entries[babyID]?.contains(where: { $0.requestID == requestID }) != true else {
            return
        }
        entries[babyID, default: []].append(contentsOf: drafts.map {
            Item(id: UUID(), babyID: babyID, requestID: requestID, draft: $0)
        })
    }

    public mutating func discardAll(for babyID: UUID) { entries[babyID] = nil }

    public mutating func finish(_ item: Item, saved: Bool) {
        guard var queue = entries[item.babyID], queue.first?.id == item.id else { return }
        queue.removeFirst()
        if !saved { queue.removeAll { $0.requestID == item.requestID } }
        entries[item.babyID] = queue.isEmpty ? nil : queue
    }
}
