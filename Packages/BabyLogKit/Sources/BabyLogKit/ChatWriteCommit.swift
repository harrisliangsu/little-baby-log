import CoreData
import Foundation

public enum ChatWriteCommit {
    public enum Failure: Error { case requiresReview, profileUnavailable }
    private static let lock = NSLock()

    /// Current-baby stable UUID and original message UUID only. Never looks up a baby by name.
    /// Serializes check-and-insert, including multiple windows retrying the same message.
    /// Returns false only when an already committed message is replayed.
    @discardableResult
    public static func record(_ plan: ChatWritePlan, babyID: UUID, requestID: UUID,
                              in context: NSManagedObjectContext) throws -> Bool {
        guard case .direct(let draft) = plan, draft.kind == .bottle || draft.kind == .water,
              draft.validationMessage == nil, (0...2000).contains(draft.amountML),
              draft.endDate == nil else { throw Failure.requiresReview }
        let key = "ai-chat-direct:" + requestID.uuidString.lowercased()
        lock.lock()
        defer { lock.unlock() }
        return try context.performIsolatedWrite { writer in
            let profiles = Baby.fetchRequest()
            profiles.predicate = NSPredicate(format: "uuid == %@", babyID as NSUUID)
            profiles.fetchLimit = 2
            let matches = try writer.fetch(profiles)
            guard matches.count == 1, let baby = matches.first else { throw Failure.profileUnavailable }
            let check = LogEvent.fetchRequest()
            check.predicate = NSPredicate(format: "externalID == %@", key)
            check.fetchLimit = 1
            if let existing = try writer.fetch(check).first {
                guard existing.baby?.uuid == babyID else { throw Failure.profileUnavailable }
                return false
            }
            let event = LogEvent.create(kind: draft.kind, for: baby, start: draft.startDate, in: writer)
            draft.apply(to: event)
            event.externalID = key
            return true
        }
    }
}
