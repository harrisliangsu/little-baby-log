import Combine
import CoreData
import Foundation

/// Diagnostic chain for one save. Values are the draft and the stored row, not the accessibility label.
final class SaveTrace: ObservableObject {
    static let shared = SaveTrace()

    @Published private(set) var summary = ""
    private(set) var lastClose = "none"
    private var lines: [String] = []

    func reset() {
        #if DEBUG
        lines.removeAll()
        lastClose = "none"
        summary = ""
        #endif
    }

    func markClosed(_ reason: String) {
        #if DEBUG
        lastClose = reason
        #endif
    }

    func record(_ line: String) {
        #if DEBUG
        lines.append(line)
        if lines.count > 8 { lines.removeFirst(lines.count - 8) }
        summary = lines.joined(separator: " | ")
        #endif
    }

    static func babyID(_ id: UUID?) -> String {
        #if DEBUG
        id.map { String($0.uuidString.prefix(8)) } ?? "nil"
        #else
        ""
        #endif
    }

    static func contextID(_ context: NSManagedObjectContext) -> String {
        #if DEBUG
        String(UInt(bitPattern: ObjectIdentifier(context)), radix: 16)
        #else
        ""
        #endif
    }
}
