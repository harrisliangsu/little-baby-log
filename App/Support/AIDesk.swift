import Foundation
import Combine
import BabyLogKit

struct AIPendingSend: Equatable {
    var baby: UUID
    var message: UUID
}

/// Settings and the chat read this one object. Keys stay in the keychain.
@MainActor
final class AIDesk: ObservableObject {
    static weak var current: AIDesk?

    /// Shared by app windows to avoid independent writers racing the same archive.
    static let shared = AIDesk()
    private let files: AIChatHistoryFiles?
    @Published private var histories: [UUID: AIChatHistory] = [:]
    @Published private var inaccessible: Set<UUID> = []
    var historyUnavailable: Bool { !inaccessible.isEmpty }
    func historyUnavailable(for baby: UUID) -> Bool { inaccessible.contains(baby) }

    init(persistsHistory: Bool = true) {
        files = persistsHistory ? AIChatHistoryFiles(directory: URL.applicationSupportDirectory
            .appendingPathComponent("PrivateChatHistory", isDirectory: true)) : nil
    }

    /// Failure to unlock/read/validate an existing file is NOT treated as a new empty history.
    func loadHistory(for baby: UUID) {
        if let history = histories[baby] {
            if inaccessible.contains(baby) { _ = persist(history) }
            return
        }
        do {
            let history = try files?.load(for: baby) ?? AIChatHistory(babyID: baby)
            histories[baby] = history
            if inaccessible.contains(baby) { inaccessible.remove(baby) }
        } catch {
            if !inaccessible.contains(baby) { inaccessible.insert(baby) }
        }
    }

    @discardableResult private func persist(_ history: AIChatHistory) -> Bool {
        do {
            try files?.save(history)
            if inaccessible.contains(history.babyID) { inaccessible.remove(history.babyID) }
            return true
        } catch {
            if !inaccessible.contains(history.babyID) { inaccessible.insert(history.babyID) }
            return false
        }
    }

    func sessions(for baby: UUID) -> [AIChatThread] {
        (histories[baby]?.sessions ?? []).sorted { $0.updatedAt > $1.updatedAt }
    }

    func isSending(baby: UUID, message: UUID, session: UUID) -> Bool {
        histories[baby]?.isSending(message: message, session: session) == true
    }

    func createConversation(for baby: UUID) { changeSelection(baby) { $0.create() } }
    func selectConversation(_ id: UUID, for baby: UUID) { changeSelection(baby) { $0.select(id) } }
    func renameConversation(_ id: UUID, for baby: UUID, to title: String) {
        changeSelection(baby) { $0.rename(id, to: title) }
    }
    func deleteConversation(_ id: UUID, for baby: UUID) { changeSelection(baby) { $0.remove(id) } }

    private func changeSelection(_ baby: UUID, _ mutate: (inout AIChatHistory) -> Void) {
        loadHistory(for: baby)
        guard var history = histories[baby] else { return }
        let previous = history.activeID
        mutate(&history)
        guard persist(history) else { return }
        if previous != history.activeID { clearPending(for: baby) }
        histories[baby] = history
    }

    private func clearPending(for baby: UUID) {
        pendingForms.discardAll(for: baby)
        if pendingSend?.baby == baby { pendingSend = nil }
        proposals = proposals.filter { $0.value.babyID != baby }
    }

    /// Explicitly removes an unreadable local history archive and starts a clean history for this baby.
    func resetUnavailableHistory(for baby: UUID) {
        try? files?.remove(for: baby)
        clearPending(for: baby)
        let fresh = AIChatHistory(babyID: baby)
        histories[baby] = fresh
        inaccessible.remove(baby)
        _ = persist(fresh)
    }

    func removeHistory(for baby: UUID) throws {
        try files?.remove(for: baby)
        clearPending(for: baby)
        histories.removeValue(forKey: baby)
        inaccessible.remove(baby)
        seeded = seeded.filter { !$0.hasPrefix(baby.uuidString + "|") }
    }

    struct ChatProposal: Equatable {
        var babyID: UUID
        var sessionID: UUID
        var plan: ChatWritePlan
        var blankCard: HomeCard?
    }

    @Published private var verification: [UUID: AIVerifyRecord] = [:]
    private var verificationRequests: [UUID: UUID] = [:]
    @Published var pendingSend: AIPendingSend?
    @Published private(set) var pendingForms = ScopedDraftQueue<EventDraft>()
    @Published private(set) var proposals: [UUID: ChatProposal] = [:]

    var sendingBabyID: UUID? {
        histories.values.first(where: { $0.active.messages.contains(where: { $0.delivery == .sending }) })?.babyID
    }

    func setProposal(_ plan: ChatWritePlan, blankCard: HomeCard?, for messageID: UUID, baby: UUID, session: UUID) {
        proposals[messageID] = ChatProposal(babyID: baby, sessionID: session, plan: plan, blankCard: blankCard)
    }

    func proposal(for messageID: UUID, session: UUID) -> ChatProposal? {
        guard let item = proposals[messageID], item.sessionID == session else { return nil }
        return item
    }

    func clearProposal(for messageID: UUID) {
        proposals[messageID] = nil
    }

    func thread(for baby: UUID) -> AIChatThread {
        histories[baby]?.active ?? AIChatHistory(babyID: baby).active
    }

    @discardableResult
    func addDraft(baby: UUID, text: String) -> UUID {
        loadHistory(for: baby)
        let thread = thread(for: baby)
        let (next, id) = thread.addingDraft(text)
        replaceThread(next)
        return id
    }

    func setText(baby: UUID, id: UUID, text: String) {
        var thread = thread(for: baby)
        guard let index = thread.messages.firstIndex(where: { $0.id == id }) else { return }
        thread.messages[index].text = text
        replaceThread(thread)
    }

    func replaceText(baby: UUID, id: UUID, text: String) {
        replaceThread(thread(for: baby).replacingText(id, text))
    }

    func cancel(baby: UUID, id: UUID) {
        replaceThread(thread(for: baby).cancelling(id))
    }

    func finish(baby: UUID, id: UUID, records: [VoiceItemDraft]) {
        replaceThread(thread(for: baby).finishing(id, records: records))
    }

    func replaceThread(_ thread: AIChatThread) {
        guard var history = histories[thread.babyID], history.update(thread) else { return }
        histories[thread.babyID] = history
        persist(history)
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
        replaceThread(thread)
    }

    /// These two messages stay on-device even when the user later continues this conversation with a provider.
    @discardableResult
    func completeLocally(baby: UUID, message id: UUID, text: String, readPlan: ChatReadPlan? = nil) -> UUID? {
        var thread = thread(for: baby)
        guard let index = thread.messages.firstIndex(where: { $0.id == id }),
              [.draft, .failed, .sending].contains(thread.messages[index].delivery) else { return nil }
        thread.messages[index].isLocalOnly = true
        thread.messages[index].localReadPlan = readPlan
        thread.messages[index].delivery = .sent
        thread.messages[index].failure = nil
        thread.messages[index].records = []
        let reply = AIChatMessage(role: .assistant, text: text, delivery: .sent, isLocalOnly: true)
        thread.messages.append(reply)
        replaceThread(thread)
        return reply.id
    }

    @Published private var seeded: Set<String> = []

    func setDelivery(baby: UUID, id: UUID, delivery: AIChatMessage.Delivery, failure: AIChatFailure? = nil) {
        var thread = thread(for: baby)
        guard let index = thread.messages.firstIndex(where: { $0.id == id }) else { return }
        thread.messages[index].delivery = delivery
        thread.messages[index].failure = delivery == .failed ? failure : nil
        if delivery != .sent { thread.messages[index].records = [] }
        replaceThread(thread)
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
        guard AIConfigurationCatalog.load().items.contains(configuration),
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
