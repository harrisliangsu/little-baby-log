import SwiftUI
import BabyLogKit

/// A sentence about records that are already on screen. Tapping a row opens that record. Nothing is written.
struct RangeSummarySheet: View {
    var total: String
    var facts: [SummaryFact]
    var names: [String]
    var onOpen: (String) -> Void

    @Environment(\.dismiss) private var dismiss
    @AppStorage(AppLanguage.storageKey) private var languageRaw = AppLanguage.storedDefault.rawValue
    @AppStorage(AIPreferences.enabledKey) private var aiEnabled = false
    @State private var consent: SummaryConsent?
    @State private var sending = false
    @State private var errorText: String?
    @State private var summary = ""

    private var language: ResolvedLanguage {
        (AppLanguage(rawValue: languageRaw) ?? .zhHans).resolved()
    }

    var body: some View {
        NavigationStack {
            List {
                Section {
                    ForEach(facts) { fact in
                        Button {
                            onOpen(fact.id)
                        } label: {
                            Text(fact.line)
                                .frame(maxWidth: .infinity, minHeight: 44, alignment: .leading)
                        }
                        .buttonStyle(.borderless)
                    }
                }
                .themedSection()
                if aiEnabled, AIRuntime.access().maySend {
                    Section {
                        Button(language == .zh ? "查看将发送的内容" : "Review what would be sent") { showPreview() }
                            .frame(minHeight: 44)
                            .disabled(sending)
                            .accessibilityIdentifier("summary-review-send")
                        if sending { ProgressView() }
                        if let errorText { Text(errorText).foregroundStyle(.red) }
                        if !summary.isEmpty {
                            Text(summary).font(.body)
                        }
                    }
                    .themedSection()
                }
            }
            .themedList()
            .navigationTitle(language == .zh ? "这段记录" : "These records")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .cancellationAction) {
                    Button(language == .zh ? "关闭" : "Close") { dismiss() }
                }
            }
            .sheet(item: $consent) { item in
                AIConsentSheet(preview: item.preview) {
                    guard !sending else { return }
                    sending = true
                    AITasks.shared.run { await run(item) }
                }
                .adoptedAppearance()
            }
        }
    }

    private func showPreview() {
        guard let active = AIConfigurationCatalog.load().active,
              AIRuntime.access().maySend else { return }
        var removed = false
        let text = AIRedactor.redact(HistorySummaryText.userText(total: total, facts: facts, language: language), names: names, removed: &removed)
        consent = SummaryConsent(
            preview: AISendPreview(provider: active.provider, task: .rangeSummary, userText: text, removedBabyNames: removed),
            configuration: active
        )
    }

    private func run(_ item: SummaryConsent) async {
        let ticket = AIFlight.shared.ticket()
        defer { sending = false }
        errorText = nil
        do {
            let data = try await AIRuntime.send(preview: item.preview, ticket: ticket, confirming: item.configuration)
            guard AIFlight.shared.isCurrent(ticket), AIPreferences.isEnabled else { return }
            summary = try AIProposalDecoder.summary(from: data).text ?? ""
        } catch AIClientError.cancelled {
            return
        } catch is CancellationError {
            return
        } catch {
            errorText = language == .zh ? "总结失败。请检查当前 AI 配置后重新预览。" : "Summary failed. Check the active AI configuration, then review again."
        }
    }
}

private struct SummaryConsent: Identifiable {
    let id = UUID()
    let preview: AISendPreview
    let configuration: AIProviderConfiguration
}
