import Foundation
import BabyLogKit

struct AIPendingSend: Equatable {
    var baby: UUID
    var message: UUID
}

/// Settings and the chat read this one object. Keys stay in the keychain.
@MainActor
final class AIDesk: ObservableObject {
    static weak var current: AIDesk?

    @Published private(set) var threads: [UUID: AIChatThread] = [:]
    @Published private var verification: [UUID: AIVerifyRecord] = [:]
    private var verificationRequests: [UUID: UUID] = [:]
    @Published var pendingSend: AIPendingSend?
    @Published private(set) var pendingForms = ScopedDraftQueue<EventDraft>()

    func thread(for baby: UUID) -> AIChatThread {
        AIChatStore.thread(baby, in: threads)
    }

    @discardableResult
    func addDraft(baby: UUID, text: String) -> UUID {
        var thread = thread(for: baby)
        let (next, id) = thread.addingDraft(text)
        threads[baby] = next
        return id
    }

    func setText(baby: UUID, id: UUID, text: String) {
        var thread = thread(for: baby)
        guard let index = thread.messages.firstIndex(where: { $0.id == id }) else { return }
        thread.messages[index].text = text
        threads[baby] = thread
    }

    func replaceText(baby: UUID, id: UUID, text: String) {
        threads[baby] = thread(for: baby).replacingText(id, text)
    }

    func cancel(baby: UUID, id: UUID) {
        threads[baby] = thread(for: baby).cancelling(id)
    }

    func finish(baby: UUID, id: UUID, records: [VoiceItemDraft]) {
        threads[baby] = thread(for: baby).finishing(id, records: records)
    }

    func replaceThread(_ thread: AIChatThread) {
        threads[thread.babyID] = thread
    }

    @discardableResult
    func seed(baby: UUID, key: String, text: String) -> UUID? {
        let token = baby.uuidString + "|" + key
        guard seeded.insert(token).inserted else { return nil }
        guard !text.isEmpty else { return nil }
        return addDraft(baby: baby, text: text)
    }

    func notePending(baby: UUID, message: UUID) {
        pendingSend = AIPendingSend(baby: baby, message: message)
    }

    func offerForms(_ drafts: [EventDraft], baby: UUID, request: UUID) {
        pendingForms.offer(drafts, babyID: baby, requestID: request)
    }

    func finishForm(_ form: ScopedDraftQueue<EventDraft>.Item, saved: Bool) {
        pendingForms.finish(form, saved: saved)
    }

    func appendReply(baby: UUID, text: String) {
        var thread = thread(for: baby)
        thread.messages.append(AIChatMessage(role: .assistant, text: text, delivery: .sent))
        threads[baby] = thread
    }

    @Published private var seeded: Set<String> = []

    func setDelivery(baby: UUID, id: UUID, delivery: AIChatMessage.Delivery, failure: AIChatFailure? = nil) {
        var thread = thread(for: baby)
        guard let index = thread.messages.firstIndex(where: { $0.id == id }) else { return }
        thread.messages[index].delivery = delivery
        thread.messages[index].failure = delivery == .failed ? failure : nil
        if delivery != .sent { thread.messages[index].records = [] }
        threads[baby] = thread
    }


    private func stamp(for configuration: AIProviderConfiguration, token: String) -> AIVerifyStamp {
        AIVerifyStamp(
            provider: configuration.provider.rawValue,
            model: configuration.model,
            lastFour: token.count >= 4 ? String(token.suffix(4)) : "",
            configurationID: configuration.id.uuidString,
            endpointHost: configuration.provider.endpoint.host ?? ""
        )
    }

    func phase(for configuration: AIProviderConfiguration) -> AICredentialPhase {
        let token = verificationToken(for: configuration) ?? ""
        return AICredentialState.phase(
            hasKey: !token.isEmpty,
            current: stamp(for: configuration, token: token),
            record: verification[configuration.id]
        )
    }

    func isRejected(_ provider: AIProviderID) -> Bool {
        guard let active = AIConfigurationCatalog.load().active, active.provider == provider else { return false }
        return phase(for: active) == .rejected
    }

    func invalidateVerification(_ id: UUID) {
        verificationRequests[id] = nil
        verification[id] = nil
    }

    func markRejected(_ configuration: AIProviderConfiguration) {
        guard AIConfigurationCatalog.load().active == configuration,
              let token = verificationToken(for: configuration) else { return }
        // Do not allow a concurrent probe to replace a rejection from a normal request.
        verificationRequests[configuration.id] = nil
        let stamp = stamp(for: configuration, token: token)
        verification[configuration.id] = AIVerifyRecord(stamp: stamp, status: .rejected)
    }

    func verify(_ configuration: AIProviderConfiguration, approved: AISendPreview) async {
        guard !Task.isCancelled,
              AIConfigurationCatalog.load().items.contains(configuration),
              let token = verificationToken(for: configuration),
              AICredentialState.mayVerify(enabled: AIPreferences.isEnabled, phase: phase(for: configuration))
        else { return }

        let id = configuration.id
        let request = UUID()
        let stamp = stamp(for: configuration, token: token)
        let ticket = AIFlight.shared.ticket()
        verificationRequests[id] = request
        verification[id] = AIVerifyRecord(stamp: stamp, status: .checking)

        var result: AIVerifyStatus?
        do {
            try await AIRuntime.verify(configuration, token: token, approved: approved, ticket: ticket)
            result = .verified
        } catch AIClientError.cancelled {
            result = nil
        } catch is CancellationError {
            result = nil
        } catch let error as AIClientError {
            switch error {
            case .http(let status) where status == 401 || status == 403:
                result = .rejected
            default:
                result = .unavailable
            }
        } catch let error as URLError where error.code == .notConnectedToInternet || error.code == .networkConnectionLost {
            result = .offline
        } catch {
            result = .unavailable
        }

        guard verificationRequests[id] == request else { return }
        verificationRequests[id] = nil
        guard !Task.isCancelled, AIPreferences.isEnabled, AIFlight.shared.isCurrent(ticket),
              AIConfigurationCatalog.load().items.contains(configuration),
              verificationToken(for: configuration) == token
        else {
            verification[id] = nil
            return
        }
        verification[id] = result.map { AIVerifyRecord(stamp: stamp, status: $0) }
    }

    private func verificationToken(for configuration: AIProviderConfiguration) -> String? {
        let token = AIKeyStore.token(account: configuration.id.uuidString)?
            .trimmingCharacters(in: .whitespacesAndNewlines)
        return token?.isEmpty == false ? token : nil
    }
}
