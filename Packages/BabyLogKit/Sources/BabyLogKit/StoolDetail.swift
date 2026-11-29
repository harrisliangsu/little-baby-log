import Foundation

/// Optional observations. None of these selections has a clinical interpretation.
public struct StoolDetail: Codable, Equatable, Sendable {
    public enum Amount: String, Codable, CaseIterable, Sendable {
        case small, medium, large

        public func label(_ language: ResolvedLanguage) -> String {
            switch self {
            case .small: return language == .zh ? "量少" : "Small"
            case .medium: return language == .zh ? "量中等" : "Medium"
            case .large: return language == .zh ? "量多" : "Large"
            }
        }
    }

    public enum Texture: String, Codable, CaseIterable, Sendable {
        case hard, formed, soft, pasty, watery, foamy

        public func label(_ language: ResolvedLanguage) -> String {
            switch self {
            case .hard: return language == .zh ? "干硬" : "Hard"
            case .formed: return language == .zh ? "成形" : "Formed"
            case .soft: return language == .zh ? "软便" : "Soft"
            case .pasty: return language == .zh ? "糊状" : "Pasty"
            case .watery: return language == .zh ? "水样" : "Watery"
            case .foamy: return language == .zh ? "泡沫" : "Foamy"
            }
        }
    }

    public enum Shade: String, Codable, CaseIterable, Sendable {
        case black, yellow, green, brown, red, white

        public func label(_ language: ResolvedLanguage) -> String {
            switch self {
            case .black: return language == .zh ? "黑色" : "Black"
            case .yellow: return language == .zh ? "黄色" : "Yellow"
            case .green: return language == .zh ? "绿色" : "Green"
            case .brown: return language == .zh ? "棕色" : "Brown"
            case .red: return language == .zh ? "红色" : "Red"
            case .white: return language == .zh ? "白色" : "White"
            }
        }
    }

    public var amount: Amount?
    public var texture: Texture?
    public var shade: Shade?

    public init(amount: Amount? = nil, texture: Texture? = nil, shade: Shade? = nil) {
        self.amount = amount
        self.texture = texture
        self.shade = shade
    }

    public static let empty = StoolDetail()
    public var isEmpty: Bool { amount == nil && texture == nil && shade == nil }

    public func localizedSummary(_ language: ResolvedLanguage) -> String? {
        let parts = [amount?.label(language), texture?.label(language), shade?.label(language)].compactMap { $0 }
        return parts.isEmpty ? nil : parts.joined(separator: " · ")
    }

    /// Stored in the existing kind-specific detail column. The discriminator keeps
    /// older solid-food JSON and future envelope versions from being interpreted as stool.
    private static let prefix = "stool.v1:"

    var storedPayload: String? {
        guard !isEmpty, let data = try? JSONEncoder().encode(self) else { return nil }
        return Self.prefix + String(decoding: data, as: UTF8.self)
    }

    static func reading(_ payload: String?) -> Self {
        guard let payload, payload.hasPrefix(prefix) else { return .empty }
        // Unknown enum values are ignored independently so a new option on a
        // different client does not hide observations that we still understand.
        let data = Data(payload.dropFirst(prefix.count).utf8)
        guard let fields = try? JSONDecoder().decode([String: String].self, from: data) else { return .empty }
        return Self(amount: fields["amount"].flatMap(Amount.init(rawValue:)),
                    texture: fields["texture"].flatMap(Texture.init(rawValue:)),
                    shade: fields["shade"].flatMap(Shade.init(rawValue:)))
    }

    static func containsEnvelope(_ payload: String?) -> Bool {
        payload?.hasPrefix(prefix) == true
    }
}
