import Foundation
import BabyLogKit

extension AIPreferences {
    static let rejectedKey = "aiAssistCredentialRejected"
}

/// One place that decides whether any assistant feature may talk to the network.
enum AIRuntime {
    @MainActor
    static func access() -> AIAccess {
        guard let configuration = AIConfigurationCatalog.load().active else {
            return AIPreferences.isEnabled ? .missingCredential : .off
        }
        return access(for: configuration)
    }

    @MainActor
    static func access(for configuration: AIProviderConfiguration) -> AIAccess {
        guard AIPreferences.isEnabled else { return .off }
        guard AIConfigurationCatalog.load().items.contains(configuration) else { return .missingCredential }
        let token = AIKeyStore.token(account: configuration.id.uuidString)?
            .trimmingCharacters(in: .whitespacesAndNewlines)
        return AIAccess.evaluate(
            enabled: true,
            hasCredential: token?.isEmpty == false,
            credentialRejected: AIDesk.current?.phase(for: configuration) == .rejected,
            isOnline: NetworkGate.shared.isOnline
        )
    }

    @MainActor
    static func send(
        preview: AISendPreview,
        ticket: Int,
        confirming configuration: AIProviderConfiguration? = nil
    ) async throws -> Data {
        let catalog = AIConfigurationCatalog.load()
        // Ordinary assistant features continue to require the active card. A Chat request
        // instead carries the exact saved card/model/effort that was displayed for approval.
        guard let active = preview.selection?.configuration ?? catalog.active,
              preview.selection?.isAvailable(in: catalog) != false,
              active.provider == preview.provider,
              configuration == nil || configuration == active else {
            throw AIClientError.noActiveProvider
        }
        let access = access(for: active)
        guard access.maySend, let token = AIKeyStore.token(account: active.id.uuidString), !token.isEmpty else {
            throw AIClientError.noActiveProvider
        }
        do {
            let response = try await AIClient(transport: LockedHostTransport()).send(
                provider: active.provider,
                preview: preview,
                token: token,
                approved: preview,
                model: preview.selection?.model ?? active.model,
                access: access,
                flight: AIFlight.shared,
                ticket: ticket
            )
            guard !Task.isCancelled, AIPreferences.isEnabled,
                  AIConfigurationCatalog.load().items.contains(active),
                  AIKeyStore.token(account: active.id.uuidString) == token,
                  AIFlight.shared.isCurrent(ticket) else { throw AIClientError.cancelled }
            return response
        } catch let error as AIClientError {
            // A 403 for an alternate model may be a model-specific restriction. Do not
            // disable the whole saved card in that case, or a key replaced during the request.
            if case .http(let code) = error, code == 401 || (code == 403 && (preview.selection?.model ?? active.model) == active.model),
               AIConfigurationCatalog.load().items.contains(active),
               AIKeyStore.token(account: active.id.uuidString) == token {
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
        let data = try await AIClient(transport: LockedHostTransport()).send(
            provider: configuration.provider, preview: preview, token: token, approved: approved,
            model: configuration.model, access: .ready, flight: AIFlight.shared, ticket: ticket
        )
        guard AIProbe.isValidResponse(data) else { throw AIClientError.unreadable }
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
