import Foundation
import BabyLogKit

extension AIPreferences {
    static let rejectedKey = "aiAssistCredentialRejected"
}

/// One place that decides whether any assistant feature may talk to the network.
enum AIRuntime {
    @MainActor
    static func access() -> AIAccess {
        let catalog = AIConfigurationCatalog.load()
        let provider = catalog.active?.provider ?? AIPreferences.provider
        let account = catalog.active?.id.uuidString ?? provider.rawValue
        let token = AIKeyStore.token(account: account)?
            .trimmingCharacters(in: .whitespacesAndNewlines)
        return AIAccess.evaluate(
            enabled: AIPreferences.isEnabled,
            hasCredential: token?.isEmpty == false,
            credentialRejected: AIDesk.current?.isRejected(provider) ?? false,
            isOnline: NetworkGate.shared.isOnline
        )
    }

    @MainActor
    static func send(
        preview: AISendPreview,
        ticket: Int,
        confirming configuration: AIProviderConfiguration? = nil
    ) async throws -> Data {
        let access = access()
        let catalog = AIConfigurationCatalog.load()
        guard let active = catalog.active, active.provider == preview.provider,
              configuration == nil || configuration == active else {
            throw AIClientError.noActiveProvider
        }
        guard access.maySend, let token = AIKeyStore.token(account: active.id.uuidString), !token.isEmpty else {
            throw AIClientError.noActiveProvider
        }
        do {
            return try await AIClient(transport: LockedHostTransport()).send(
                provider: active.provider,
                preview: preview,
                token: token,
                approved: preview,
                model: active.model,
                access: access,
                flight: AIFlight.shared,
                ticket: ticket
            )
        } catch let error as AIClientError {
            if case .http(let code) = error, code == 401 || code == 403 {
                AIDesk.current?.markRejected(active)
                AIFlight.shared.cancelAll()
            }
            throw error
        }
    }

    static func verificationPreview(for configuration: AIProviderConfiguration) -> AISendPreview {
        AISendPreview(provider: configuration.provider, task: .connectionTest,
                      userText: AIProbe.userText, removedBabyNames: false)
    }

    /// An explicitly approved, fixed test request can check any saved card, including a
    /// previously rejected key. Normal assistant requests still use only the active card.
    @MainActor
    static func verify(
        _ configuration: AIProviderConfiguration,
        token: String,
        approved: AISendPreview,
        ticket: Int
    ) async throws {
        let preview = verificationPreview(for: configuration)
        guard !Task.isCancelled, approved == preview, AIPreferences.isEnabled, AIFlight.shared.isCurrent(ticket),
              AIConfigurationCatalog.load().items.contains(configuration), !token.isEmpty,
              AIKeyStore.token(account: configuration.id.uuidString)?
                .trimmingCharacters(in: .whitespacesAndNewlines) == token
        else { throw AIClientError.cancelled }
        guard NetworkGate.shared.isOnline else { throw URLError(.notConnectedToInternet) }
        _ = try await AIClient(transport: LockedHostTransport()).send(
            provider: configuration.provider, preview: preview, token: token, approved: approved,
            model: configuration.model, access: .ready, flight: AIFlight.shared, ticket: ticket
        )
    }
}

/// In-flight assistant work. Closing the switch cancels these tasks and invalidates their tickets.
final class AITasks: @unchecked Sendable {
    static let shared = AITasks()

    private let lock = NSLock()
    private var tasks: [UUID: Task<Void, Never>] = [:]

    func run(_ operation: @escaping @MainActor () async -> Void) {
        let id = UUID()
        let task = Task { @MainActor in
            await operation()
            self.finish(id)
        }
        lock.lock()
        tasks[id] = task
        lock.unlock()
    }

    func cancelAll() {
        AIFlight.shared.cancelAll()
        lock.lock()
        let running = Array(tasks.values)
        tasks.removeAll()
        lock.unlock()
        running.forEach { $0.cancel() }
    }

    private func finish(_ id: UUID) {
        lock.lock()
        tasks[id] = nil
        lock.unlock()
    }
}
