import CoreData
import Foundation

/// Selections for companion entries on a new diaper form. Each primary type keeps
/// its own choices, so switching the type doesn't turn unrelated toggles on.
public struct DiaperCompanions {
    public enum Choice: String, CaseIterable, Identifiable {
        case pee, poop, change
        public var id: Self { self }
    }

    private var overrides: [DiaperKind: [Choice: Bool]] = [:]

    public init() {}

    public static func offered(for primary: DiaperKind) -> [Choice] {
        switch primary {
        case .wet: return [.change]
        case .dirty: return [.pee, .change]
        case .mixed: return [.change]
        case .dry: return [.pee, .poop]
        }
    }

    public func includes(_ choice: Choice, for primary: DiaperKind) -> Bool {
        guard Self.offered(for: primary).contains(choice) else { return false }
        return overrides[primary]?[choice] ?? (choice == .change && primary != .dry)
    }

    public mutating func set(_ choice: Choice, included: Bool, for primary: DiaperKind) {
        guard Self.offered(for: primary).contains(choice) else { return }
        overrides[primary, default: [:]][choice] = included
    }

    /// Called exactly once for a newly inserted primary inside its save
    /// transaction. Pee/poop are intentionally independent observations; only
    /// the generated change follows the primary when it is edited or deleted.
    public func create(for event: LogEvent, in context: NSManagedObjectContext) throws {
        guard event.kind == .diaper, let primary = event.diaperKind else { return }
        guard let baby = event.baby, let start = event.startDate else {
            throw IsolatedWriteError.recordUnavailable
        }
        for choice in Self.offered(for: primary) where includes(choice, for: primary) {
            if choice == .change {
                try WetDiaperLink.ensureChange(for: event, in: context)
            } else {
                let companion = LogEvent.create(kind: .diaper, for: baby, start: start, in: context)
                companion.diaperKind = choice == .pee ? .wet : .dirty
            }
        }
    }
}
