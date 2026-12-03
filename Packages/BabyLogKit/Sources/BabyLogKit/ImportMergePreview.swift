import Foundation

/// Summarizes the exact plan awaiting approval (not just the contents of the file).
public struct ImportMergePreview: Equatable, Sendable {
    public struct Target: Equatable, Sendable {
        public var count = 0
        public var byKind: [EventKind: Int] = [:]
        public var dateRange: ClosedRange<Date>?
    }

    public private(set) var actions: [ImportAction: Int] = [:]
    public private(set) var targets: [UUID: Target] = [:]

    public init(file: ImportFile, plan: [PlannedImport]) {
        let rows = Dictionary(file.rows.map { ($0.line, $0.field) }, uniquingKeysWith: { first, _ in first })
        for item in plan {
            actions[item.action, default: 0] += 1
            guard item.action == .insert, let id = item.babyID, let field = rows[item.line],
                  let kind = field.kind, let start = field.start else { continue }
            var target = targets[id] ?? Target()
            target.count += 1
            target.byKind[kind, default: 0] += 1
            let last = field.end ?? start
            target.dateRange = min(target.dateRange?.lowerBound ?? start, start)...max(target.dateRange?.upperBound ?? start, last)
            targets[id] = target
        }
    }
}
