import SwiftUI
import BabyLogKit

/// Shows the provider, host, and exact text before anything is sent.
struct AIConsentSheet: View {
    let preview: AISendPreview
    var onApprove: () -> Void
    @Environment(\.dismiss) private var dismiss
    @AppStorage(AppLanguage.storageKey) private var languageRaw = AppLanguage.storedDefault.rawValue

    private var language: ResolvedLanguage {
        (AppLanguage(rawValue: languageRaw) ?? .zhHans).resolved()
    }

    var body: some View {
        NavigationStack {
            List {
                Section {
                    LabeledContent(language == .zh ? "供应商" : "Provider", value: preview.provider.displayName(chinese: language == .zh))
                    LabeledContent(language == .zh ? "地址" : "Host", value: preview.host)
                    if let selection = preview.selection {
                        LabeledContent(language == .zh ? "模型" : "Model", value: selection.model)
                        LabeledContent(language == .zh ? "思考深度" : "Thinking depth",
                                       value: selection.depth.title(chinese: language == .zh))
                    }
                    if preview.removedBabyNames {
                        Text(language == .zh ? "宝宝姓名已替换。" : "Baby names were replaced.")
                            .font(.footnote)
                    }
                    Text(preview.userText)
                        .font(.footnote)
                        .textSelection(.enabled)
                    Text(language == .zh
                         ? "发送后由该供应商处理。本应用不声称对方零留存。取消则什么都不发。"
                         : "Sending gives this text to that provider. This app does not claim they keep nothing. Cancel sends nothing.")
                        .font(.footnote)
                        .foregroundStyle(.secondary)
                }
                .themedSection()
            }
            .themedList()
            .navigationTitle(language == .zh ? "确认发送" : "Confirm send")
            .toolbar {
                ToolbarItem(placement: .cancellationAction) {
                    Button(language == .zh ? "取消" : "Cancel") { dismiss() }
                }
                ToolbarItem(placement: .confirmationAction) {
                    Button(language == .zh ? "发送" : "Send") {
                        onApprove()
                        dismiss()
                    }
                    .accessibilityIdentifier("ai-consent-send")
                }
            }
        }
    }
}
