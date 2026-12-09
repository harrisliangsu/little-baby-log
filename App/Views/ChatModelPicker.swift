import SwiftUI
import BabyLogKit

/// Selection belongs to this chat; opening the picker does not switch the app's saved default.
struct ChatModelPicker: View {
    let selection: AIChatRequestSelection?
    let onChoose: (AIChatRequestSelection) -> Void
    @Environment(\.dismiss) private var dismiss
    @AppStorage(AppLanguage.storageKey) private var languageRaw = AppLanguage.storedDefault.rawValue
    @State private var catalog = AIConfigurationCatalog.load()
    @State private var draft: AIChatRequestSelection?

    private var chinese: Bool {
        (AppLanguage(rawValue: languageRaw) ?? .zhHans).resolved() == .zh
    }

    init(selection: AIChatRequestSelection?, onChoose: @escaping (AIChatRequestSelection) -> Void) {
        self.selection = selection
        self.onChoose = onChoose
        let initial = AIConfigurationCatalog.load()
        _catalog = State(initialValue: initial)
        let card = initial.active ?? initial.items.first
        _draft = State(initialValue: selection.flatMap { $0.isAvailable(in: initial) ? $0 : nil }
                       ?? card.map { AIChatRequestSelection(configuration: $0) })
    }

    var body: some View {
        NavigationStack {
            Form {
                if let choice = draft {
                    Section {
                        Picker(chinese ? "供应商" : "Provider", selection: Binding(
                            get: { choice.configuration.id },
                            set: { id in
                                if let card = catalog.items.first(where: { $0.id == id }) {
                                    draft = AIChatRequestSelection(configuration: card)
                                }
                            }
                        )) {
                            ForEach(catalog.items) { card in
                                Text(cardLabel(card)).tag(card.id)
                            }
                        }
                        .pickerStyle(.menu)
                        .accessibilityIdentifier("chat-provider-picker")
                        Picker(chinese ? "模型" : "Model", selection: Binding(
                            get: { choice.model },
                            set: { draft = AIChatRequestSelection(configuration: choice.configuration,
                                                                  model: $0, depth: choice.depth) }
                        )) {
                            ForEach(AIModelCatalog.choices(for: choice.configuration.provider)) { model in
                                Text(model.title(chinese: chinese)).tag(model.rawID)
                            }
                        }
                        .pickerStyle(.menu)
                        .accessibilityIdentifier("chat-model-picker")
                        let depths = AIModelCatalog.depths(for: choice.configuration.provider, model: choice.model)
                        if depths.count > 1 {
                            Picker(chinese ? "思考深度" : "Thinking depth", selection: Binding(
                                get: { choice.depth },
                                set: { draft = AIChatRequestSelection(configuration: choice.configuration,
                                                                      model: choice.model, depth: $0) }
                            )) {
                                ForEach(depths) { depth in
                                    Text(depth.title(chinese: chinese)).tag(depth)
                                }
                            }
                            .pickerStyle(.menu)
                            .accessibilityIdentifier("chat-thinking-picker")
                        }
                    }
                    .themedSection()
                }
                Section {
                    NavigationLink(chinese ? "管理供应商" : "Manage providers") {
                        AISettingsView()
                    }
                    .accessibilityIdentifier("chat-provider-settings")
                }
                .themedSection()
            }
            .themedList()
            .onAppear { reload() }
            .navigationTitle(chinese ? "对话模型" : "Chat model")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .cancellationAction) {
                    Button(chinese ? "取消" : "Cancel") { dismiss() }
                }
                ToolbarItem(placement: .confirmationAction) {
                    Button(chinese ? "完成" : "Done") {
                        guard let choice = draft, choice.isAvailable(in: AIConfigurationCatalog.load()) else {
                            reload()
                            return
                        }
                        onChoose(choice)
                        dismiss()
                    }
                    .disabled(draft == nil)
                    .accessibilityIdentifier("chat-model-done")
                }
            }
        }
    }

    private func reload() {
        let updated = AIConfigurationCatalog.load()
        catalog = updated
        if let draft, draft.isAvailable(in: updated) { return }
        draft = (updated.active ?? updated.items.first).map { AIChatRequestSelection(configuration: $0) }
    }

    private func cardLabel(_ card: AIProviderConfiguration) -> String {
        let name = card.provider.displayName(chinese: chinese)
        guard catalog.items.filter({ $0.provider == card.provider }).count > 1 else { return name }
        // Two keys may use exactly the same provider and model; distinguish them without reading either key.
        let index = catalog.items.filter { $0.provider == card.provider }.firstIndex { $0.id == card.id } ?? 0
        return "\(name) · \(index + 1) (\(card.model))"
    }
}
