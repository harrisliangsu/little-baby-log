import Foundation

/// A connection check. It names the model and carries no baby data.
public enum AIProbe {
    public static let userText = "Return json {\"ok\":true}."

    /// Accepts a non-empty SSE completion or a JSON completion object without a top-level `error`.
    /// Rejects HTML captive portals, empty bodies, and HTTP-200 error wrappers.
    public static func isValidResponse(_ data: Data) -> Bool {
        if let streamed = AIStreamDecoder.assembledText(from: data, contentType: nil), !streamed.isEmpty {
            return true
        }
        guard let root = try? JSONSerialization.jsonObject(with: data) as? [String: Any],
              root["error"] == nil else {
            return false
        }
        if let choices = root["choices"] as? [[String: Any]],
           let message = choices.first?["message"] as? [String: Any],
           let content = message["content"] as? String {
            return !content.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty
        }
        return root["ok"] != nil
    }
}

public struct AIVerifyStamp: Equatable, Sendable {
    public var provider: String
    public var model: String
    public var lastFour: String
    public var configurationID: String
    public var endpointHost: String

    public init(provider: String, model: String, lastFour: String, configurationID: String = "", endpointHost: String = "") {
        self.provider = provider
        self.model = model
        self.lastFour = lastFour
        self.configurationID = configurationID
        self.endpointHost = endpointHost
    }
}

public enum AIVerifyStatus: Equatable, Sendable {
    case checking
    case verified
    case rejected
    case offline
    case unavailable
}

public struct AIVerifyRecord: Equatable, Sendable {
    public var stamp: AIVerifyStamp
    public var status: AIVerifyStatus

    public init(stamp: AIVerifyStamp, status: AIVerifyStatus) {
        self.stamp = stamp
        self.status = status
    }
}

public enum AICredentialPhase: Equatable, Sendable {
    case unconfigured
    case savedUnverified
    case checking
    case verified
    case rejected
    case offline
    case unavailable
}

public enum AICredentialState {
    /// A saved key with no matching check is not treated as connected.
    /// A check for another provider, model, or key suffix does not count.
    public static func phase(hasKey: Bool, current: AIVerifyStamp, record: AIVerifyRecord?) -> AICredentialPhase {
        guard hasKey else { return .unconfigured }
        guard let record, record.stamp == current else { return .savedUnverified }
        switch record.status {
        case .checking: return .checking
        case .verified: return .verified
        case .rejected: return .rejected
        case .offline: return .offline
        case .unavailable: return .unavailable
        }
    }

    /// The switch has to be on. Saving a key is not enough, and a closed switch cannot verify.
    public static func mayVerify(enabled: Bool, phase: AICredentialPhase) -> Bool {
        guard enabled else { return false }
        switch phase {
        case .savedUnverified, .rejected, .offline, .unavailable: return true
        case .unconfigured, .checking, .verified: return false
        }
    }
}

public struct AIChatMessage: Identifiable, Equatable, Sendable, Codable {
    public enum Delivery: String, Codable, Equatable, Sendable {
        case draft
        case sending
        case sent
        case failed
        case cancelled
    }

    public enum Role: String, Codable, Sendable {
        case user, assistant
    }

    public var id: UUID
    public var role: Role
    public var text: String
    public var delivery: Delivery
    public var records: [VoiceItemDraft]
    /// Local-query results and their requests must not become model history.
    public var isLocalOnly: Bool
    /// Metadata for resolving date-only follow-ups to a completed read. Never sent to a provider.
    public var localReadPlan: ChatReadPlan?
    /// Set only while `delivery` is `.failed`. Never a key or a response body.
    public var failure: AIChatFailure?

    public init(id: UUID = UUID(), role: Role = .user, text: String, delivery: Delivery, records: [VoiceItemDraft] = [], failure: AIChatFailure? = nil, isLocalOnly: Bool = false, localReadPlan: ChatReadPlan? = nil) {
        self.id = id
        self.role = role
        self.text = text
        self.delivery = delivery
        self.records = records
        self.failure = failure
        self.isLocalOnly = isLocalOnly
        self.localReadPlan = localReadPlan
    }
}

extension AIChatMessage {
    // Persist text and completed read metadata, never a write proposal, voice recording, or in-flight task.
    private enum CodingKeys: String, CodingKey { case id, role, text, delivery, failure, isLocalOnly, localReadPlan }
    public init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        let delivery = try c.decode(Delivery.self, forKey: .delivery)
        self.init(id: try c.decode(UUID.self, forKey: .id), role: try c.decode(Role.self, forKey: .role),
                  text: try c.decode(String.self, forKey: .text), delivery: delivery == .sending ? .cancelled : delivery,
                  failure: try c.decodeIfPresent(String.self, forKey: .failure).flatMap(AIChatFailure.init(rawValue:)),
                  isLocalOnly: try c.decode(Bool.self, forKey: .isLocalOnly))
        if role == .user, self.delivery == .sent, isLocalOnly {
            // Ignore an unavailable/malformed optional context without dropping the text.
            localReadPlan = try? c.decodeIfPresent(ChatReadPlan.self, forKey: .localReadPlan)
        }
    }

    public func encode(to encoder: Encoder) throws {
        var c = encoder.container(keyedBy: CodingKeys.self)
        try c.encode(id, forKey: .id)
        try c.encode(role, forKey: .role)
        try c.encode(text, forKey: .text)
        try c.encode(delivery, forKey: .delivery)
        try c.encodeIfPresent(failure?.rawValue, forKey: .failure)
        try c.encode(isLocalOnly, forKey: .isLocalOnly)
        if role == .user, delivery == .sent, isLocalOnly {
            try c.encodeIfPresent(localReadPlan, forKey: .localReadPlan)
        }
    }
}

public struct AIChatThread: Identifiable, Codable, Equatable, Sendable {
    public var id: UUID
    public var customTitle: String?
    public var updatedAt: Date
    public var babyID: UUID
    public var messages: [AIChatMessage]

    public init(id: UUID = UUID(), babyID: UUID, messages: [AIChatMessage] = [], updatedAt: Date = .now) {
        self.id = id
        self.updatedAt = updatedAt
        self.customTitle = nil
        self.babyID = babyID
        self.messages = messages
    }

    /// Do not jump over a newer unresolved data question to reuse a stale record type.
    public func localReadContext(before id: UUID) -> ChatReadPlan? {
        for message in messages.prefix(while: { $0.id != id }).reversed() where message.role == .user {
            if message.delivery == .sent, message.isLocalOnly, let plan = message.localReadPlan {
                return plan
            }
            if !ChatMessageContext.hasWriteIntent(message.text),
               message.isLocalOnly || ChatMessageContext.expectsStoredFacts(message.text) ||
                ChatReadPlan.followUpPeriod(message.text) != nil {
                return nil
            }
        }
        return nil
    }

    public func addingDraft(_ text: String) -> (AIChatThread, UUID) {
        let message = AIChatMessage(text: text, delivery: .draft)
        var copy = self
        copy.messages.append(message)
        return (copy, message.id)
    }

    public func replacingText(_ id: UUID, _ text: String) -> AIChatThread {
        var copy = self
        guard let index = copy.messages.firstIndex(where: { $0.id == id }) else { return copy }
        guard copy.messages[index].delivery == .draft || copy.messages[index].delivery == .failed else { return copy }
        copy.messages[index].text = text
        copy.messages[index].delivery = .draft
        copy.messages[index].records = []
        copy.messages[index].failure = nil
        return copy
    }

    /// Cancel keeps the row and drops any records that were not confirmed.
    public func cancelling(_ id: UUID) -> AIChatThread {
        var copy = self
        guard let index = copy.messages.firstIndex(where: { $0.id == id }) else { return copy }
        copy.messages[index].delivery = .cancelled
        copy.messages[index].records = []
        return copy
    }

    public func finishing(_ id: UUID, records: [VoiceItemDraft]) -> AIChatThread {
        var copy = self
        guard let index = copy.messages.firstIndex(where: { $0.id == id }) else { return copy }
        guard copy.messages[index].delivery == .sending else { return copy }
        copy.messages[index].delivery = .sent
        copy.messages[index].records = records
        return copy
    }
}

public enum AIChatStore {
    public static func thread(_ baby: UUID, in threads: [UUID: AIChatThread]) -> AIChatThread {
        threads[baby] ?? AIChatThread(babyID: baby)
    }
}
