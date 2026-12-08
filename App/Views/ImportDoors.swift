import SwiftUI
import BabyLogKit

struct ManualImport: Identifiable {
    let id = UUID()
    let table: ImportTable
}

struct AssistExcerpt: Identifiable {
    let id = UUID()
    let text: String
}

/// Column choices stay on the phone. Nothing is uploaded.
struct ImportManualMapSheet: View {
    let table: ImportTable
    var onMapped: (ImportFile, Data) -> Void

    @Environment(\.dismiss) private var dismiss
    @AppStorage(AppLanguage.storageKey) private var languageRaw = AppLanguage.storedDefault.rawValue
    @State private var targets: [String: String] = [:]

    private var language: ResolvedLanguage {
        (AppLanguage(rawValue: languageRaw) ?? .zhHans).resolved()
    }

    var body: some View {
        NavigationStack {
            Form {
                Section {
                    Text(language == .zh
                         ? "在这台手机上选择每一列对应什么。不会发给 AI。"
                         : "Choose what each column means on this phone. Nothing is sent.")
                        .font(.footnote)
                }
                Section {
                    ForEach(table.headers, id: \.self) { header in
                        Picker(header, selection: binding(header)) {
                            Text(language == .zh ? "不用" : "Skip").tag("")
                            ForEach(StandardImporter.columns, id: \.self) { column in
                                Text(column).tag(column)
                            }
                        }
                    }
                }
            }
            .navigationTitle(language == .zh ? "对应列" : "Columns")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .cancellationAction) {
                    Button(language == .zh ? "取消" : "Cancel") { dismiss() }
                }
                ToolbarItem(placement: .confirmationAction) {
                    Button(language == .zh ? "检查" : "Check") { apply() }
                }
            }
        }
    }

    private func binding(_ header: String) -> Binding<String> {
        Binding(get: { targets[header] ?? "" }, set: { targets[header] = $0 })
    }

    private func apply() {
        let mappings = table.headers.map { header in
            ColumnMapping(source: header, target: (targets[header]?.isEmpty == false) ? targets[header] : nil)
        }
        let file = ImportIntake.applyManualMap(table, mappings: mappings)
        let source = StandardImporter.schemaCSV(headers: table.headers, rows: table.rows, mappings: mappings)
        onMapped(file, source)
        dismiss()
    }
}

/// Confirms, then sends only the extracted text to the current chat endpoint.
struct ImportAssistSheet: View {
    var onFile: (ImportFile) -> Void
    @State private var editableExcerpt: String
    @State private var consent: ImportAssistConsent?

    init(excerpt: String, onFile: @escaping (ImportFile) -> Void) {
        _editableExcerpt = State(initialValue: excerpt)
        self.onFile = onFile
    }

    @Environment(\.dismiss) private var dismiss
    @AppStorage(AppLanguage.storageKey) private var languageRaw = AppLanguage.storedDefault.rawValue
    @State private var errorText: String?
    @State private var sending = false
    @State private var assistTask: Task<Void, Never>?
    @State private var isDismissed = false

    private var language: ResolvedLanguage {
        (AppLanguage(rawValue: languageRaw) ?? .zhHans).resolved()
    }

    var body: some View {
        NavigationStack {
            Form {
                Section {
                    Text(language == .zh
                         ? "文件文字可能包含宝宝的健康记录。发送前可删减；下一步会显示接收方与完整发送内容。"
                         : "File text may include health notes. You can remove details before sending; the next step shows the recipient and full text.")
                }
                Section {
                    TextEditor(text: $editableExcerpt)
                        .font(.footnote)
                        .frame(minHeight: 200)
                        .accessibilityLabel(language == .zh ? "待发送的文件文字" : "File text to send")
                }
                if let errorText {
                    Text(errorText).foregroundStyle(.red)
                }
            }
            .navigationTitle(language == .zh ? "发给当前 AI" : "Send to the assistant")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .cancellationAction) {
                    Button(language == .zh ? "取消" : "Cancel") {
                        cancelInFlight()
                        dismiss()
                    }
                    .accessibilityIdentifier("import-assist-cancel")
                }
                ToolbarItem(placement: .confirmationAction) {
                    Button(language == .zh ? "预览" : "Review") { showPreview() }
                        .disabled(sending || editableExcerpt.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty)
                        .accessibilityIdentifier("import-assist-send")
                }
            }
            .onDisappear { cancelInFlight() }
            .sheet(item: $consent) { item in
                AIConsentSheet(preview: item.preview) {
                    guard !sending, !isDismissed else { return }
                    sending = true
                    let ticket = AIFlight.shared.ticket()
                    assistTask?.cancel()
                    assistTask = Task { @MainActor in
                        await send(item, ticket: ticket)
                    }
                }
                .adoptedAppearance()
            }
        }
    }

    private func cancelInFlight() {
        isDismissed = true
        assistTask?.cancel()
        assistTask = nil
    }

    private func showPreview() {
        guard let active = AIConfigurationCatalog.load().active, AIRuntime.access().maySend else {
            errorText = language == .zh ? "AI 已关闭，没有发送。" : "The assistant is off. Nothing was sent."
            return
        }
        let preview = AISendPreview(
            provider: active.provider,
            task: .columnMapping,
            userText: ImportIntake.assistPrompt(editableExcerpt),
            removedBabyNames: false
        )
        consent = ImportAssistConsent(preview: preview, configuration: active)
    }

    private func send(_ item: ImportAssistConsent, ticket: Int) async {
        defer {
            sending = false
            assistTask = nil
        }
        errorText = nil
        ImportTraffic.noteModelRequest(lane: .assisted)
        do {
            let data = try await AIRuntime.send(
                preview: item.preview, ticket: ticket, confirming: item.configuration
            )
            guard !Task.isCancelled, !isDismissed, AIFlight.shared.isCurrent(ticket) else { return }
            let json = try AIProposalDecoder.modelJSON(from: data)
            let file = StandardImporter.parse(data: json)
            guard !Task.isCancelled, !isDismissed else { return }
            guard file.fileProblems.isEmpty else {
                errorText = language == .zh ? "返回的内容不是标准导入格式。" : "The reply was not the standard import format."
                return
            }
            onFile(file)
            dismiss()
        } catch AIClientError.cancelled {
            return
        } catch is CancellationError {
            return
        } catch {
            guard !Task.isCancelled, !isDismissed else { return }
            errorText = language == .zh ? "没有发送成功。文件没有写入。" : "The send failed. Nothing was written."
        }
    }

}

private struct ImportAssistConsent: Identifiable {
    let id = UUID()
    let preview: AISendPreview
    let configuration: AIProviderConfiguration
}
