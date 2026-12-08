import Foundation
import Security
import BabyLogKit

/// API keys stay in the Keychain on this device only. They are not synced, logged, or put in the snapshot.
enum AIKeyStore {
    private static let service = "com.harrisliangsu.littlebabylog.ai"

    enum ReadResult {
        case found(String)
        case notFound
        case unavailable(OSStatus)
    }

    @discardableResult
    static func save(_ token: String, provider: AIProviderID) -> Bool {
        save(token, account: provider.rawValue)
    }

    @discardableResult
    static func save(_ token: String, account: String) -> Bool {
        let data = Data(token.utf8)
        let matchQuery: [String: Any] = [
            kSecClass as String: kSecClassGenericPassword,
            kSecAttrService as String: service,
            kSecAttrAccount as String: account,
            kSecAttrSynchronizable as String: false,
        ]
        let attributesToUpdate: [String: Any] = [
            kSecValueData as String: data,
            kSecAttrAccessible as String: kSecAttrAccessibleWhenUnlockedThisDeviceOnly,
        ]
        let updateStatus = SecItemUpdate(matchQuery as CFDictionary, attributesToUpdate as CFDictionary)
        if updateStatus == errSecSuccess {
            return true
        }
        if updateStatus == errSecItemNotFound {
            var addQuery = matchQuery
            addQuery[kSecValueData as String] = data
            addQuery[kSecAttrAccessible as String] = kSecAttrAccessibleWhenUnlockedThisDeviceOnly
            return SecItemAdd(addQuery as CFDictionary, nil) == errSecSuccess
        }
        return false
    }

    static func token(provider: AIProviderID) -> String? {
        if let active = AIConfigurationCatalog.load().active, active.provider == provider {
            return token(account: active.id.uuidString) ?? token(account: provider.rawValue)
        }
        return token(account: provider.rawValue)
    }

    static func readToken(account: String) -> ReadResult {
        let query: [String: Any] = [
            kSecClass as String: kSecClassGenericPassword,
            kSecAttrService as String: service,
            kSecAttrAccount as String: account,
            kSecReturnData as String: true,
            kSecMatchLimit as String: kSecMatchLimitOne,
        ]
        var item: CFTypeRef?
        let status = SecItemCopyMatching(query as CFDictionary, &item)
        if status == errSecSuccess, let data = item as? Data, let value = String(data: data, encoding: .utf8) {
            return .found(value)
        }
        if status == errSecItemNotFound {
            return .notFound
        }
        return .unavailable(status)
    }

    static func token(account: String) -> String? {
        if case .found(let value) = readToken(account: account) { return value }
        return nil
    }

    static func delete(provider: AIProviderID) {
        delete(account: provider.rawValue)
    }

    static func delete(account: String) {
        let query: [String: Any] = [
            kSecClass as String: kSecClassGenericPassword,
            kSecAttrService as String: service,
            kSecAttrAccount as String: account,
        ]
        SecItemDelete(query as CFDictionary)
    }

    static func lastFour(account: String) -> String {
        guard let token = token(account: account), token.count >= 4 else { return "" }
        return String(token.suffix(4))
    }

    static func lastFour(provider: AIProviderID) -> String {
        lastFour(account: AIConfigurationCatalog.load().active?.id.uuidString ?? provider.rawValue)
    }

    /// Copies provider-keyed keys into configuration accounts once. If the Keychain is inaccessible
    /// (for example during a locked-device background wakeup) or any move fails, aborts without
    /// writing the catalog so migration retries cleanly on the next unlocked launch.
    static func migrateLegacyConfigurations() {
        let defaults = UserDefaults.standard
        guard defaults.data(forKey: AIConfigurationCatalog.storageKey) == nil else { return }
        var keys: [String: String] = [:]
        for provider in AIProviderID.allCases {
            switch readToken(account: provider.rawValue) {
            case .found(let token):
                keys[provider.rawValue] = token
            case .notFound:
                continue
            case .unavailable:
                return
            }
        }
        let result = AIConfigurationMigration.migrate(
            storedProvider: defaults.string(forKey: AIPreferences.providerKey),
            modelJSON: defaults.string(forKey: AIPreferences.modelsKey) ?? "",
            keys: keys
        )
        var allMoved = true
        for move in result.moves {
            if save(move.token, account: move.toAccount), token(account: move.toAccount) == move.token {
                delete(account: move.fromAccount)
            } else {
                allMoved = false
            }
        }
        guard allMoved else { return }
        result.catalog.save()
    }
}

enum AIPreferences {
    static let enabledKey = "aiAssistEnabled"
    static let providerKey = "aiAssistProvider"
    static let voiceNoticeKey = "aiVoiceNoticeAck"

    static var isEnabled: Bool { UserDefaults.standard.bool(forKey: enabledKey) }

    static var provider: AIProviderID {
        if let active = AIConfigurationCatalog.load().active { return active.provider }
        let raw = UserDefaults.standard.string(forKey: providerKey) ?? ""
        return AIProviderID(rawValue: raw) ?? .deepseek
    }

    /// One local JSON map, provider id to model id. Not a keychain item.
    static let modelsKey = "aiAssistModels"

    static func selection() -> AIModelSelection {
        AIModelSelection(json: UserDefaults.standard.string(forKey: modelsKey) ?? "")
    }

    /// The model for this provider only. A missing or foreign ID becomes that provider's default.
    static func modelID(for provider: AIProviderID) -> String {
        if let active = AIConfigurationCatalog.load().active, active.provider == provider {
            return active.model
        }
        return selection().current(for: provider)
    }

    static func setModel(_ rawID: String, for provider: AIProviderID) {
        UserDefaults.standard.set(selection().choosing(rawID, for: provider).json, forKey: modelsKey)
    }
}
