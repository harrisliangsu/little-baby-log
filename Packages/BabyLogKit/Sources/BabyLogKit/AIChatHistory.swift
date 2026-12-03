import Foundation

/// A per-profile index. The selected ID and all transcript edits are committed together.
public struct AIChatHistory: Codable, Equatable, Sendable {
    public let babyID: UUID
    public private(set) var activeID: UUID
    public private(set) var sessions: [AIChatThread]
    fileprivate let version: Int

    public init(babyID: UUID) {
        self.babyID = babyID
        // A stable empty selection until the first onAppear or explicit user action.
        self.activeID = babyID
        self.sessions = [AIChatThread(id: babyID, babyID: babyID, updatedAt: .distantPast)]
        self.version = 1
    }

    public var active: AIChatThread {
        sessions.first { $0.id == activeID } ?? AIChatThread(id: activeID, babyID: babyID, updatedAt: .distantPast)
    }

    public func isSending(message id: UUID, session: UUID) -> Bool {
        activeID == session && active.messages.contains { $0.id == id && $0.delivery == .sending }
    }

    /// A stale write cannot resurrect a deleted thread or replace another conversation.
    @discardableResult public mutating func update(_ thread: AIChatThread, now: Date = .now) -> Bool {
        guard thread.babyID == babyID, thread.id == activeID,
              let index = sessions.firstIndex(where: { $0.id == thread.id }) else { return false }
        var copy = thread
        copy.updatedAt = now
        sessions[index] = copy
        return true
    }

    private mutating func cancelInFlight() {
        guard let index = sessions.firstIndex(where: { $0.id == activeID }) else { return }
        for i in sessions[index].messages.indices where sessions[index].messages[i].delivery == .sending {
            sessions[index].messages[i].delivery = .cancelled
            sessions[index].messages[i].records = []
        }
    }

    public mutating func create() {
        if active.messages.isEmpty && active.customTitle == nil { return }
        cancelInFlight()
        let next = AIChatThread(babyID: babyID)
        sessions.append(next)
        activeID = next.id
    }

    public mutating func select(_ id: UUID) {
        guard id != activeID, sessions.contains(where: { $0.id == id }) else { return }
        cancelInFlight()
        // A never-used, untitled composer is not a conversation.
        let previous = activeID
        sessions.removeAll { $0.id == previous && $0.messages.isEmpty && $0.customTitle == nil }
        activeID = id
    }

    public mutating func rename(_ id: UUID, to name: String) {
        guard let index = sessions.firstIndex(where: { $0.id == id }) else { return }
        let title = name.trimmingCharacters(in: .whitespacesAndNewlines)
        sessions[index].customTitle = title.isEmpty ? nil : String(title.prefix(80))
    }

    public mutating func remove(_ id: UUID) {
        sessions.removeAll { $0.id == id }
        guard activeID == id else { return }
        if let last = sessions.max(by: { $0.updatedAt < $1.updatedAt }) {
            activeID = last.id
        } else {
            let next = AIChatThread(babyID: babyID)
            activeID = next.id
            sessions = [next]
        }
    }

    fileprivate func valid(for baby: UUID) -> Bool {
        version == 1 && babyID == baby && sessions.contains { $0.id == activeID }
            && sessions.allSatisfy { $0.babyID == baby }
            && Set(sessions.map(\.id)).count == sessions.count
    }
}

/// Only device-local protected files, never UserDefaults, the shared widget group or iCloud.
public struct AIChatHistoryFiles: Sendable {
    public let directory: URL
    public init(directory: URL) { self.directory = directory }

    private func url(_ baby: UUID) -> URL {
        directory.appendingPathComponent(baby.uuidString + ".json", isDirectory: false)
    }

    public func load(for baby: UUID) throws -> AIChatHistory {
        let data: Data
        do { data = try Data(contentsOf: url(baby)) }
        catch let error as CocoaError where error.code == .fileReadNoSuchFile { return AIChatHistory(babyID: baby) }
        let history = try JSONDecoder().decode(AIChatHistory.self, from: data)
        guard history.valid(for: baby) else { throw CocoaError(.fileReadCorruptFile) }
        return history
    }

    public func save(_ history: AIChatHistory) throws {
        guard history.valid(for: history.babyID) else { throw CocoaError(.fileWriteUnknown) }
        var folder = directory
        #if os(iOS)
        try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true,
                                                attributes: [.protectionKey: FileProtectionType.complete])
        // Set this before writing the very first transcript, including on existing directories.
        var values = URLResourceValues()
        values.isExcludedFromBackup = true
        try folder.setResourceValues(values)
        #else
        try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
        #endif
        let data = try JSONEncoder().encode(history)
        #if os(iOS)
        try data.write(to: url(history.babyID), options: [.atomic, .completeFileProtection])
        #else
        try data.write(to: url(history.babyID), options: .atomic)
        #endif
    }

    public func remove(for baby: UUID) throws {
        do { try FileManager.default.removeItem(at: url(baby)) }
        catch let error as CocoaError where error.code == .fileNoSuchFile || error.code == .fileReadNoSuchFile {}
    }
}
