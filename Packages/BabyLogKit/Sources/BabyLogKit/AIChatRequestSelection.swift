import Foundation

public enum AIThinkingDepth: String, Codable, CaseIterable, Hashable, Sendable, Identifiable {
    case automatic, off, low, high, max
    public var id: Self { self }

    public func title(chinese: Bool) -> String {
        switch self {
        case .automatic: return chinese ? "模型默认" : "Model default"
        case .off: return chinese ? "关闭" : "Off"
        case .low: return chinese ? "低" : "Low"
        case .high: return chinese ? "高" : "High"
        case .max: return chinese ? "最高" : "Maximum"
        }
    }
}

public extension AIModelCatalog {
    /// 2026-12-02: https://platform.kimi.ai/docs/api/models-overview
    /// https://api-docs.deepseek.com/guides/thinking_mode/
    /// Match the exact model, not a prefix: newly added models have no effort UI until verified.
    static func depths(for provider: AIProviderID, model: String) -> [AIThinkingDepth] {
        switch (provider, model) {
        case (.deepseek, "deepseek-flash"), (.deepseek, "deepseek-v4-pro"):
            return [.automatic, .off, .low, .high, .max]
        case (.kimiAI, "kimi-k3.1-pro"), (.kimiCN, "kimi-k3.1-pro"),
             (.kimiAI, "kimi-k3.1-pro-highspeed"), (.kimiCN, "kimi-k3.1-pro-highspeed"),
             (.kimiAI, "kimi-k3"), (.kimiCN, "kimi-k3"):
            return [.automatic, .low, .high, .max]
        default:
            return [.automatic]
        }
    }
}

/// An immutable snapshot for one chat, never a global active-card change.
/// The credential lives in the keychain, not in this value or in conversation history.
public struct AIChatRequestSelection: Codable, Equatable, Sendable {
    public let configuration: AIProviderConfiguration
    public let model: String
    public let depth: AIThinkingDepth

    public init(configuration: AIProviderConfiguration, model: String? = nil, depth: AIThinkingDepth = .automatic) {
        self.configuration = configuration
        let resolved = AIModelCatalog.resolve(model ?? configuration.model, for: configuration.provider)
        self.model = resolved
        self.depth = AIModelCatalog.depths(for: configuration.provider, model: resolved).contains(depth) ? depth : .automatic
    }

    /// Revalidate persisted settings and the exact card snapshot at send time. Never fall back to
    /// another provider/card after the person reviewed a request.
    public func isAvailable(in catalog: AIConfigurationCatalog) -> Bool {
        catalog.items.contains(configuration) && isSupported
    }

    public var isSupported: Bool {
        AIModelCatalog.choices(for: configuration.provider).contains { $0.rawID == model }
            && AIModelCatalog.depths(for: configuration.provider, model: model).contains(depth)
    }
}
