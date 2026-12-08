import SwiftUI
import UIKit
import CoreData
import BabyLogKit

/// Normal Chat is persisted per baby. Scoped import, reminder and summary sessions are temporary.
struct AIChatView: View {
    let baby: Baby
    var summaryTotal: String?
    var summaryFacts: [SummaryFact] = []
    var mapping: AISendPreview?
    var reminder = false
    var onOpenFact: ((String) -> Void)?
    var onMapping: (([ColumnMapping]) -> Void)?
    var onReminder: ((CareRule) -> Void)?

    @EnvironmentObject private var sharedDesk: AIDesk
    @StateObject private var scopedDesk = AIDesk(persistsHistory: false)
    @EnvironmentObject private var voice: VoiceSession
    @EnvironmentObject private var activity: BabyActivity
    @Environment(\.dismiss) private var dismiss
    @Environment(\.persistence) private var persistence
    @Environment(\.managedObjectContext) private var context
    @FetchRequest(fetchRequest: Baby.lblAllByCreation()) private var babies: FetchedResults<Baby>
    @AppStorage(AppLanguage.storageKey) private var languageRaw = AppLanguage.storedDefault.rawValue
    @State private var composer = ""
    @State private var presentedForm: ScopedDraftQueue<EventDraft>.Item?
    @State private var completedFormID: UUID?
    @State private var consent: ChatSendConsent?
    @State private var showVoiceNotice = false
    @State private var showHistory = false
    @State private var showOptions = false
    @State private var resetUnavailablePresented = false
    @State private var destination: ChatDestinationSheet?
    @State private var reviewing: ChatReviewSheet?
    @AppStorage("chatSelectedConfigurationID") private var configurationKey = ""
    @AppStorage("chatSelectedModel") private var modelKey = ""
    @AppStorage("chatSelectedThinkingDepth") private var depthKey = AIThinkingDepth.automatic.rawValue
    @State private var sendAnchors: [UUID: Date] = [:]

    private var isScoped: Bool { mapping != nil || reminder || summaryTotal != nil }
    private var desk: AIDesk { isScoped ? scopedDesk : sharedDesk }
    private var modelSelection: AIChatRequestSelection? {
        let catalog = AIConfigurationCatalog.load()
        if !isScoped, let id = UUID(uuidString: configurationKey),
           let configuration = catalog.items.first(where: { $0.id == id }) {
            return AIChatRequestSelection(configuration: configuration, model: modelKey.isEmpty ? nil : modelKey,
                                          depth: AIThinkingDepth(rawValue: depthKey) ?? .automatic)
        }
        return catalog.active.map { AIChatRequestSelection(configuration: $0) }
    }
    @AppStorage(AIPreferences.voiceNoticeKey) private var voiceNoticeAck = false

    private var language: ResolvedLanguage {
        (AppLanguage(rawValue: languageRaw) ?? .zhHans).resolved()
    }
    private var babyID: UUID {
        baby.uuid ?? UUID(uuidString: "00000000-0000-0000-0000-000000000001")!
    }
    private var thread: AIChatThread { desk.thread(for: babyID) }
    private var modelTitle: String {
        guard let choice = modelSelection else { return language == .zh ? "模型" : "Model" }
        return AIModelCatalog.choices(for: choice.configuration.provider)
            .first(where: { $0.id == choice.model })?.title ?? choice.model
    }

    var body: some View {
        NavigationStack {
            VStack(spacing: 0) {
                ScrollViewReader { proxy in
                    ScrollView {
                        LazyVStack(alignment: .leading, spacing: 12) {
                            if thread.messages.isEmpty && summaryFacts.isEmpty {
                                Text(language == .zh ? "可以问问题，也可以说出要记的事。" : "Ask a question, or say what to log.")
                                    .foregroundStyle(.secondary)
                                    .frame(maxWidth: .infinity, alignment: .leading)
                            }
                            ForEach(summaryFacts) { fact in
                                Button(fact.line) { onOpenFact?(fact.id) }
                                    .frame(minHeight: 44)
                            }
                            ForEach(thread.messages) { message in
                                messageRow(message).id(message.id)
                            }
                        }
                        .padding()
                    }
                    .onChange(of: thread.messages.last?.id, initial: true) { _, lastID in
                        if let lastID {
                            proxy.scrollTo(lastID, anchor: .bottom)
                        }
                    }
                    .onChange(of: thread.id) { _, _ in
                        if let last = thread.messages.last { proxy.scrollTo(last.id, anchor: .bottom) }
                    }
                }
                .accessibilityIdentifier("ai-chat")
                .scrollDismissesKeyboard(.interactively)
                .safeAreaInset(edge: .bottom) { composerBar }
                .overlay(alignment: .bottom) {
                    if voice.isPresented && voice.host == .chat {
                        VoiceCapturePanel(voice: voice, language: language) { text in
                            guard !desk.historyUnavailable(for: babyID) else { return }
                            let id = desk.addDraft(baby: babyID, text: text)
                            if let message = desk.thread(for: babyID).messages.first(where: { $0.id == id }) {
                                prepareSend(message)
                            }
                        }
                    }
                }
            }
            .navigationTitle(baby.displayName)
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                if !isScoped {
                    ToolbarItem(placement: .topBarLeading) {
                        Button { showHistory = true } label: { Image(systemName: "clock.arrow.circlepath") }
                            .accessibilityLabel(language == .zh ? "历史会话" : "Chat history")
                            .accessibilityIdentifier("chat-history-button")
                    }
                    ToolbarItemGroup(placement: .topBarTrailing) {
                        Button { showOptions = true } label: {
                            Label(modelTitle, systemImage: "slider.horizontal.3")
                                .labelStyle(.titleAndIcon)
                                .font(.subheadline)
                                .lineLimit(1)
                        }
                        .accessibilityLabel(language == .zh ? "模型与思考深度" : "Model and thinking depth")
                        .accessibilityIdentifier("chat-model-options")
                        Button { dismiss() } label: {
                            Image(systemName: "xmark")
                        }
                        .accessibilityLabel(language == .zh ? "关闭" : "Close")
                        .accessibilityIdentifier("chat-close")
                    }
                } else {
                    ToolbarItem(placement: .cancellationAction) {
                        Button(language == .zh ? "关闭" : "Close") { dismiss() }
                            .accessibilityIdentifier("chat-close")
                    }
                }
            }
            .onAppear {
                desk.loadHistory(for: babyID)
                seed()
                flushPending()
                showPendingForm()
            }
            .onChange(of: desk.pendingForms.first(for: babyID)?.id) { _, _ in
                showPendingForm()
            }
            .onChange(of: desk.pendingSend) { _, _ in flushPending() }
            .onChange(of: babyID) { _, id in desk.loadHistory(for: id) }
            .onChange(of: thread.id) { _, _ in
                composer = ""
                voice.discard()
            }
            .sheet(isPresented: $showHistory) {
                AIChatHistoryView(babyID: babyID, chinese: language == .zh)
                    .environmentObject(desk)
                    .adoptedAppearance()
            }
            .sheet(isPresented: $showOptions) {
                ChatModelPicker(selection: modelSelection) { selection in
                    configurationKey = selection.configuration.id.uuidString
                    modelKey = selection.model
                    depthKey = selection.depth.rawValue
                    showOptions = false
                }
                .adoptedAppearance()
            }
            .sheet(item: $reviewing) { item in
                if item.session == thread.id {
                    EventEditorView(baby: baby, target: item.target, onFinish: { saved in
                        if saved, item.session == thread.id {
                            desk.clearProposal(for: item.id)
                            var updated = thread
                            updated.messages.append(AIChatMessage(role: .assistant, text: language == .zh ? "已记录。" : "Logged.",
                                                                  delivery: .sent, isLocalOnly: true))
                            desk.replaceThread(updated)
                        }
                    })
                    .adoptedAppearance()
                }
            }
            .sheet(item: $destination) { item in
                ChatOperationSheet(destination: item.destination, baby: baby, language: language)
                    .adoptedAppearance()
            }
            .sheet(item: $consent) { item in
                AIConsentSheet(preview: item.preview) {
                    startSend(item.preview, message: item.id, configuration: item.configuration, session: item.session, anchor: item.anchor, hasWriteIntent: item.hasWriteIntent)
                }
                .adoptedAppearance()
            }
            .safeAreaInset(edge: .top, spacing: 0) {
                if desk.historyUnavailable(for: babyID) {
                    HStack(spacing: 12) {
                        Text(language == .zh ? "会话历史暂时无法读取或保存。" : "Chat history is temporarily unavailable.")
                            .font(.footnote)
                            .foregroundStyle(.secondary)
                        Spacer(minLength: 4)
                        Button(language == .zh ? "重试" : "Retry") {
                            desk.loadHistory(for: babyID)
                        }
                        .font(.footnote.weight(.semibold))
                        Button(language == .zh ? "重置" : "Reset", role: .destructive) {
                            resetUnavailablePresented = true
                        }
                        .font(.footnote.weight(.semibold))
                    }
                    .padding(.horizontal, 12)
                    .padding(.vertical, 8)
                    .background(.bar)
                }
            }
            .confirmationDialog(
                language == .zh ? "重置损坏的会话历史？" : "Reset corrupted chat history?",
                isPresented: $resetUnavailablePresented,
                titleVisibility: .visible
            ) {
                Button(language == .zh ? "重置历史" : "Reset history", role: .destructive) {
                    desk.resetUnavailableHistory(for: babyID)
                }
                Button(language == .zh ? "取消" : "Cancel", role: .cancel) {}
            } message: {
                Text(language == .zh
                     ? "仅清除无法读取的本地会话文件，不会影响宝宝护理记录。"
                     : "Only the unreadable local chat archive is cleared. Baby records are kept.")
            }
            .alert(language == .zh ? "语音转写" : "Speech recognition", isPresented: $showVoiceNotice) {
                Button(language == .zh ? "知道了" : "OK") { voiceNoticeAck = true }
                Button(language == .zh ? "取消" : "Cancel", role: .cancel) {}
            } message: {
                Text(language == .zh
                     ? "语音可能会交给 Apple 转写。录音不保留。"
                     : "Speech may go to Apple for transcription. Audio is not kept.")
            }
            .sheet(item: $presentedForm, onDismiss: {
                if let id = completedFormID,
                   let item = desk.pendingForms.first(for: babyID), item.id == id {
                    desk.finishForm(item, saved: false)
                }
                completedFormID = nil
                showPendingForm()
            }) { form in
                if form.babyID == baby.uuid {
                    EventEditorView(baby: baby, target: .seeded(form.draft), onFinish: { saved in
                        desk.finishForm(form, saved: saved)
                    })
                    .onAppear { completedFormID = form.id }
                    .adoptedAppearance()
                }
            }
        }
    }

    private func showPendingForm() {
        guard presentedForm == nil, completedFormID == nil, let id = baby.uuid else { return }
        presentedForm = desk.pendingForms.first(for: id)
    }

    @ViewBuilder
    private func messageRow(_ message: AIChatMessage) -> some View {
        let mine = message.role == .user
        let displayText = mine ? message.text : shown(message.text)
        HStack {
            if mine { Spacer(minLength: 40) }
            VStack(alignment: .leading, spacing: 8) {
                Text(displayText)
                    .textSelection(.enabled)
                    .padding(12)
                    .background(mine ? Color.accentColor.opacity(0.9) : Color(.secondarySystemBackground), in: RoundedRectangle(cornerRadius: 16, style: .continuous))
                    .foregroundStyle(mine ? Color.white : Color.primary)
                if !mine, !message.text.isEmpty {
                    Button(language == .zh ? "复制" : "Copy") {
                        UIPasteboard.general.string = displayText
                    }
                    .font(.footnote)
                    .accessibilityIdentifier("ai-copy")
                }
                if let proposal = desk.proposal(for: message.id, session: thread.id) {
                    operationCard(proposal, id: message.id)
                }
                deliveryControls(message)
            }
            if !mine { Spacer(minLength: 40) }
        }
    }

    private func shown(_ text: String) -> String {
        let clean = ChatSurface.present(text).text
        return clean.isEmpty ? (language == .zh ? "请在卡片中核对后记录。" : "Review the card before logging.") : clean
    }

    @ViewBuilder
    private func deliveryControls(_ message: AIChatMessage) -> some View {
        let mine = message.role == .user
        switch message.delivery {
            case .draft:
                Button(language == .zh ? "发送" : "Send") { prepareSend(message) }
                    .frame(minHeight: 44)
            case .sending:
                HStack {
                    ProgressView()
                    Button(language == .zh ? "取消" : "Cancel") {
                        AITasks.shared.cancelAll()
                        desk.cancel(baby: babyID, id: message.id)
                        activity.endAI(babyID)
                    }
                }
            case .failed:
                VStack(alignment: mine ? .trailing : .leading, spacing: 4) {
                    Text((message.failure ?? .unread).text(chinese: language == .zh))
                        .font(.subheadline)
                        .foregroundStyle(.secondary)
                        .fixedSize(horizontal: false, vertical: true)
                        .accessibilityIdentifier("ai-chat-error")
                    Button(language == .zh ? "重试" : "Try again") { prepareSend(message) }
                        .frame(minHeight: 44)
                }
            case .cancelled:
                Text(language == .zh ? "已取消" : "Cancelled")
                    .font(.footnote)
                    .foregroundStyle(.secondary)
            case .sent:
                EmptyView()
            }
    }

    @ViewBuilder
    private func operationCard(_ proposal: AIDesk.ChatProposal, id: UUID) -> some View {
        switch proposal.plan {
        case .review(let draft):
            Button {
                let target = proposal.blankCard.map(EditorTarget.card) ?? .seeded(draft)
                reviewing = ChatReviewSheet(id: id, target: target, session: thread.id)
            } label: {
                Label(language == .zh ? "核对并记录 · " + Zh.kind(draft.kind) : "Review and log · " + draft.kind.title,
                      systemImage: "square.and.pencil")
            }
            .buttonStyle(.bordered)
            .frame(minHeight: 44)
            .accessibilityIdentifier("chat-record-review")
        case .open(let route):
            Button {
                destination = ChatDestinationSheet(destination: route)
            } label: {
                Label(ChatOperationSheet.title(for: route, language: language), systemImage: "arrow.up.right.square")
            }
            .buttonStyle(.bordered)
            .frame(minHeight: 44)
            .accessibilityIdentifier("chat-operation-card")
        case .direct, .clarify:
            EmptyView()
        }
    }

    private var composerBar: some View {
        HStack(alignment: .bottom, spacing: 4) {
            TextField(language == .zh ? "查询或记录…" : "Ask or log…", text: $composer, axis: .vertical)
                .lineLimit(1...6)
                .padding(.horizontal, 16)
                .padding(.vertical, 12)
                .frame(minHeight: 52, alignment: .leading)
                .accessibilityIdentifier("ai-chat-input")
            Image(systemName: "mic.fill")
                .frame(width: 44, height: 44)
                .contentShape(Rectangle())
                .gesture(
                    DragGesture(minimumDistance: 0)
                        .onChanged { value in
                            if voice.machine.phase == .idle || voice.machine.phase == .denied || voice.machine.phase == .interrupted {
                                startVoice()
                            }
                            if voiceNoticeAck { voice.move(value.translation.height) }
                        }
                        .onEnded { _ in
                            if voice.machine.phase == .holding || voice.machine.phase == .recording {
                                voice.release()
                            }
                        }
                )
                .accessibilityIdentifier("ai-chat-mic")
                .accessibilityAddTraits(.isButton)
                .accessibilityLabel(voiceIsRecording
                    ? (language == .zh ? "停止录音" : "Stop recording")
                    : (language == .zh ? "开始录音" : "Start recording"))
                .accessibilityAction {
                    if voiceIsRecording { voice.release() }
                    else { startVoice() }
                }
                .accessibilityAction(named: Text(language == .zh ? "取消录音" : "Cancel recording")) {
                    if voice.isPresented { voice.discard() }
                }
            Button(action: sendComposer) {
                Image(systemName: "arrow.up.circle.fill")
                    .font(.system(size: 28))
                    .foregroundStyle(composer.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty ? Color.secondary : Color.accentColor)
                    .frame(width: 44, height: 44)
            }
            .disabled(composer.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty || desk.historyUnavailable(for: babyID))
            .accessibilityIdentifier("ai-chat-send")
            .accessibilityLabel(language == .zh ? "发送" : "Send")
        }
        .background(Color(.secondarySystemBackground), in: RoundedRectangle(cornerRadius: 24, style: .continuous))
        .padding(.horizontal, 12)
        .padding(.top, 8)
        .padding(.bottom, 10)
        .frame(maxWidth: .infinity, minHeight: 64)
        .background(.bar)
        .accessibilityElement(children: .contain)
        .accessibilityIdentifier("composer-bar")
    }

    private var voiceIsRecording: Bool {
        voice.machine.phase == .holding || voice.machine.phase == .recording
    }

    private func startVoice() {
        guard voiceNoticeAck else {
            showVoiceNotice = true
            return
        }
        voice.pressDown(language: language, host: .chat)
    }

    private func sendComposer() {
        guard !desk.historyUnavailable(for: babyID) else { return }
        let text = composer.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !text.isEmpty else { return }
        let id = desk.addDraft(baby: babyID, text: text)
        composer = ""
        if let message = desk.thread(for: babyID).messages.first(where: { $0.id == id }) {
            prepareSend(message)
        }
    }

    private func flushPending() {
        guard let pending = desk.pendingSend, pending.baby == babyID,
              let message = desk.thread(for: babyID).messages.first(where: { $0.id == pending.message }) else { return }
        desk.pendingSend = nil
        prepareSend(message)
    }

    private func seed() {
        if let summaryTotal, let id = desk.seed(baby: babyID, key: "summary-\(summaryTotal)", text: summaryTotal),
           let message = desk.thread(for: babyID).messages.first(where: { $0.id == id }) {
            prepareSend(message)
        }
        if let mapping, let id = desk.seed(baby: babyID, key: "mapping-\(mapping.id)", text: language == .zh ? "看列名" : "Columns"),
           let message = desk.thread(for: babyID).messages.first(where: { $0.id == id }) {
            prepareSend(message)
        }
        if reminder {
            desk.seed(baby: babyID, key: "reminder", text: "")
        }
    }

    private func prepareSend(_ message: AIChatMessage) {
        guard (message.delivery == .draft || message.delivery == .failed),
              !thread.messages.contains(where: { $0.delivery == .sending }),
              consent == nil else { return }
        let anchor = sendAnchors[message.id] ?? Date()
        sendAnchors[message.id] = anchor
        let session = thread.id
        let others = babies.map(\.displayName).filter { $0 != baby.displayName }
        let redacted = VoiceDrafts.redact(transcript: message.text, currentBaby: baby.displayName, otherBabies: others)
        if !isScoped && (redacted.map.mentionedTokens.contains(where: { $0 != "Current" })
                         || ChatMessageContext.referencesOtherChildren(message.text)) {
            desk.completeLocally(baby: babyID, message: message.id, text: language == .zh
                                 ? "请先切换到你想查询或记录的宝宝。" : "Switch to the baby you want to look up or log for first.")
            return
        }
        let hasWriteIntent = ChatMessageContext.hasWriteIntent(message.text)
        if !isScoped {
            if !hasWriteIntent && ChatReadPlan.hasNumericConstraint(message.text)
                && ChatMessageContext.expectsStoredFacts(message.text) {
                clarifyNumericFilter(message.id)
                return
            }
            if let plan = ChatReadPlan.parse(message.text, now: anchor) {
                finishRead(plan, message: message.id, anchor: anchor)
                return
            }
            if ChatReadPlan.followUpPeriod(message.text) != nil {
                if let previous = thread.localReadContext(before: message.id),
                   let plan = ChatReadPlan.followUp(message.text, previous: previous, now: anchor) {
                    finishRead(plan, message: message.id, anchor: anchor)
                } else {
                    desk.completeLocally(baby: babyID, message: message.id, text: language == .zh
                        ? "你想查哪项记录？可以连同日期一起说，比如「昨天排便几次」。"
                        : "Which records and date do you mean? For example, “how many bowel movements yesterday?”")
                }
                return
            }
            if let plan = ChatWritePlanner.local(message.text, now: anchor) {
                applyWrite(plan, message: message.id, session: session)
                return
            }
            if !hasWriteIntent && ChatReadPlan.hasClockConstraint(message.text)
                && ChatMessageContext.expectsStoredFacts(message.text) {
                // The provider schema only represents calendar dates; do not substitute a full day.
                clarifyClockRange(message.id)
                return
            }
        }
        guard let selection = modelSelection else {
            desk.setDelivery(baby: babyID, id: message.id, delivery: .failed, failure: .noProvider)
            return
        }
        let active = selection.configuration
        let access = AIRuntime.access(for: active)
        guard access.maySend else {
            desk.setDelivery(baby: babyID, id: message.id, delivery: .failed, failure: AIChatFailure.from(access: access))
            return
        }
        let preview: AISendPreview
        if let mapping {
            preview = AISendPreview(
                provider: active.provider, task: mapping.task, userText: mapping.userText,
                removedBabyNames: mapping.removedBabyNames
            )
        } else if summaryTotal != nil {
            preview = AISendPreview(
                provider: active.provider, task: .rangeSummary,
                userText: HistorySummaryText.userText(total: message.text, facts: summaryFacts, language: language),
                removedBabyNames: false
            )
        } else if reminder {
            preview = AISendPreview(
                provider: active.provider, task: .reminderDraft,
                userText: "Return JSON with text, minutes, anchor. The anchor is start or end.\n" + redacted.text,
                removedBabyNames: redacted.replaced
            )
        } else {
            preview = ChatMessageContext.preview(thread: thread, message: message, anchor: anchor, babyName: baby.displayName,
                                                 otherNames: others, provider: active.provider)
        }
        // A provider request, including any continued conversation context, never leaves before consent.
        consent = ChatSendConsent(id: message.id, preview: preview.selecting(selection), configuration: active,
                                  session: session, anchor: anchor, hasWriteIntent: hasWriteIntent)
    }

    private func startSend(_ preview: AISendPreview, message id: UUID, configuration: AIProviderConfiguration,
                           session: UUID, anchor: Date, hasWriteIntent: Bool) {
        let delivery = thread.messages.first { $0.id == id }?.delivery
        guard thread.id == session, delivery == .draft || delivery == .failed,
              !thread.messages.contains(where: { $0.delivery == .sending }) else { return }
        desk.setDelivery(baby: babyID, id: id, delivery: .sending)
        activity.beginAI(babyID)
        AITasks.shared.run {
            await submit(preview, message: id, configuration: configuration, session: session,
                         anchor: anchor, hasWriteIntent: hasWriteIntent)
        }
    }

    private func submit(_ preview: AISendPreview, message id: UUID, configuration: AIProviderConfiguration,
                        session: UUID, anchor: Date, hasWriteIntent: Bool) async {
        defer { activity.endAI(babyID) }
        let ticket = AIFlight.shared.ticket()
        do {
            let data = try await AIRuntime.send(preview: preview, ticket: ticket, confirming: configuration)
            guard desk.isSending(baby: babyID, message: id, session: session) else { return }
            guard AIPreferences.isEnabled, AIFlight.shared.isCurrent(ticket) else {
                desk.cancel(baby: babyID, id: id)
                return
            }
            if mapping != nil {
                let columns = try AIProposalDecoder.columns(from: data)
                desk.setDelivery(baby: babyID, id: id, delivery: .sent)
                onMapping?(columns)
                return
            }
            if summaryTotal != nil {
                let text = try AIProposalDecoder.summary(from: data).text ?? ""
                desk.setText(baby: babyID, id: id, text: text)
                desk.setDelivery(baby: babyID, id: id, delivery: .sent)
                return
            }
            if reminder {
                let draft = try AIProposalDecoder.reminder(from: data)
                let text = draft.text?.trimmingCharacters(in: .whitespacesAndNewlines) ?? ""
                guard !text.isEmpty, let minutes = draft.minutes else {
                    desk.setDelivery(baby: babyID, id: id, delivery: .failed, failure: .unread)
                    return
                }
                let anchor: FeedIntervalAnchor = draft.anchor == "end" ? .end : .start
                let rule = CareRule(reminderText: text, source: .anyFeed, trigger: .intervalSinceLast(minutes: minutes, anchor: anchor))
                desk.setDelivery(baby: babyID, id: id, delivery: .sent)
                onReminder?(rule)
                return
            }
            let raw = (try? AIProposalDecoder.modelJSON(from: AIStreamDecoder.normalizedChatBody(from: data))) ?? data
            if !hasWriteIntent, let plan = ChatReadPlan.decodeTool(raw, now: anchor) {
                if let question = thread.messages.first(where: { $0.id == id }) {
                    if ChatReadPlan.hasNumericConstraint(question.text) {
                        clarifyNumericFilter(id)
                        return
                    }
                    if ChatReadPlan.hasClockConstraint(question.text) {
                        clarifyClockRange(id)
                        return
                    }
                }
                finishRead(plan, message: id, anchor: anchor)
                return
            }
            if hasWriteIntent, let plan = ChatWritePlanner.model(response: data, now: anchor) {
                applyWrite(plan, message: id, session: session)
                return
            }
            // For a request about stored facts, accept only a typed query against the local store.
            if !hasWriteIntent, ChatMessageContext.expectsStoredFacts(thread.messages.first { $0.id == id }?.text ?? "") {
                desk.completeLocally(baby: babyID, message: id, text: language == .zh
                    ? "没能确定要查的记录。可以试试「昨天喝了多少奶」或「最近一次体温」。"
                    : "I couldn’t determine the records to query. Try “total milk yesterday” or “last temperature”.")
                return
            }
            let outcome = try AIProposalDecoder.chatOutcome(from: data)
            switch outcome {
            case .reply(let text):
                desk.setDelivery(baby: babyID, id: id, delivery: .sent)
                desk.appendReply(baby: babyID, text: text)
            case .records(let items) where hasWriteIntent:
                guard persistence.canEdit(baby) else {
                    desk.completeLocally(baby: babyID, message: id, text: language == .zh
                        ? "这是只读共享宝宝，无法写入记录。"
                        : "This shared baby is view-only and cannot be edited.")
                    return
                }
                let others = babies.map(\.displayName).filter { $0 != baby.displayName }
                let userText = thread.messages.first { $0.id == id }?.text ?? ""
                let map = VoiceDrafts.redact(transcript: userText, currentBaby: baby.displayName, otherBabies: others).map
                let resolved = VoiceDrafts.resolve(items: items, anchor: VoiceAnchor(startedAt: anchor, timeZone: .current), map: map)
                let drafts = resolved.compactMap { $0.editableDraft(fallbackStart: anchor) }
                if drafts.count == 1, let single = drafts.first {
                    applyWrite(.review(single), message: id, session: session)
                } else if drafts.count > 1 {
                    desk.completeLocally(baby: babyID, message: id, text: language == .zh
                        ? "已生成 \(drafts.count) 张核对卡片，请逐条确认记录。"
                        : "Prepared \(drafts.count) review forms to confirm one by one.")
                    desk.offerForms(drafts, baby: babyID, request: id)
                } else {
                    applyWrite(.clarify, message: id, session: session)
                }
            case .records:
                // An ordinary answer cannot turn into a local write or a database response.
                throw AIClientError.unreadable
            }
        } catch AIClientError.cancelled {
            if desk.isSending(baby: babyID, message: id, session: session) { desk.cancel(baby: babyID, id: id) }
        } catch is CancellationError {
            if desk.isSending(baby: babyID, message: id, session: session) { desk.cancel(baby: babyID, id: id) }
        } catch {
            if desk.isSending(baby: babyID, message: id, session: session) {
                desk.setDelivery(baby: babyID, id: id, delivery: .failed, failure: AIChatFailure.from(error))
            }
        }
    }

    private func clarifyNumericFilter(_ message: UUID) {
        desk.completeLocally(baby: babyID, message: message, text: language == .zh
            ? "暂不支持按数值筛选，没有返回未筛选的统计。你可以让我列出对应日期的记录。"
            : "I can’t filter records by amount yet, so I didn’t give an unfiltered count. You can ask me to list the records for those dates.")
    }

    private func clarifyClockRange(_ message: UUID) {
        desk.completeLocally(baby: babyID, message: message, text: language == .zh
            ? "请把时间写成同一天的 24 小时区间，比如「今天10:00到11:00喂奶几次」。我没有按整天统计。"
            : "Use a same-day 24-hour range, for example “today 10:00–11:00 how many feeds”. I did not count the whole day.")
    }

    private func finishRead(_ plan: ChatReadPlan, message id: UUID, anchor: Date) {
        guard baby.uuid == babyID, !baby.isDeleted else { return }
        do {
            let result = try ChatLocalRead.answer(plan, baby: baby, in: context, language: language, now: anchor)
            desk.completeLocally(baby: babyID, message: id, text: result, readPlan: plan)
        } catch {
            desk.setDelivery(baby: babyID, id: id, delivery: .failed, failure: .unread)
        }
    }

    private func applyWrite(_ plan: ChatWritePlan, message id: UUID, session: UUID) {
        guard thread.id == session, baby.uuid == babyID, !baby.isDeleted else { return }
        switch plan {
        case .direct:
            guard persistence.canEdit(baby) else {
                desk.completeLocally(baby: babyID, message: id, text: language == .zh
                    ? "这是只读共享宝宝，无法写入记录。"
                    : "This shared baby is view-only and cannot be edited.")
                return
            }
            do {
                let inserted = try ChatWriteCommit.record(plan, babyID: babyID, requestID: id, in: context)
                desk.completeLocally(baby: babyID, message: id, text: inserted
                    ? (language == .zh ? "已记录。" : "Logged.")
                    : (language == .zh ? "这条已记录，没有重复写入。" : "Already logged. No duplicate was added."))
            } catch {
                desk.setDelivery(baby: babyID, id: id, delivery: .failed, failure: .unread)
            }
        case .review:
            guard persistence.canEdit(baby) else {
                desk.completeLocally(baby: babyID, message: id, text: language == .zh
                    ? "这是只读共享宝宝，无法写入记录。"
                    : "This shared baby is view-only and cannot be edited.")
                return
            }
            let userText = thread.messages.first { $0.id == id }?.text ?? ""
            let blankCard = ChatWritePlanner.blankCard(for: userText)
            if let replyID = desk.completeLocally(baby: babyID, message: id, text: language == .zh ? "打开卡片继续。" : "Open the card to continue.") {
                desk.setProposal(plan, blankCard: blankCard, for: replyID, baby: babyID, session: session)
            }
        case .open:
            if let replyID = desk.completeLocally(baby: babyID, message: id, text: language == .zh ? "打开卡片继续。" : "Open the card to continue.") {
                desk.setProposal(plan, blankCard: nil, for: replyID, baby: babyID, session: session)
            }
        case .clarify:
            desk.completeLocally(baby: babyID, message: id, text: language == .zh
                ? "你想记录哪一项？可以补充类型、时间和数值。" : "What would you like to log? Add a type, time, or amount.")
        }
    }
}

private struct ChatReviewSheet: Identifiable {
    let id: UUID
    let target: EditorTarget
    let session: UUID
}

private struct ChatSendConsent: Identifiable {
    let id: UUID
    let preview: AISendPreview
    let configuration: AIProviderConfiguration
    let session: UUID
    let anchor: Date
    let hasWriteIntent: Bool
}
