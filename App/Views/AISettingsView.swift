import SwiftUI
import BabyLogKit

/// Assistant switch plus one card per saved provider. A saved key is not a verified connection.
struct AISettingsView: View {
    var notice: String = ""
    @EnvironmentObject private var desk: AIDesk
    @AppStorage(AIPreferences.enabledKey) private var enabled = false
    @AppStorage(AppLanguage.storageKey) private var languageRaw = AppLanguage.storedDefault.rawValue
    @State private var catalog = AIConfigurationCatalog.load()
    @State private var sheet: ProviderSheet?
    @State private var pendingDelete: UUID?
    @State private var verificationTarget: AIProviderConfiguration?

    private var language: ResolvedLanguage {
        (AppLanguage(rawValue: languageRaw) ?? .zhHans).resolved()
    }

    var body: some View {
        Form {
            Section {
                if !notice.isEmpty {
                    Text(notice)
                }
                Toggle(language == .zh ? "使用 AI 助手" : "Use the assistant", isOn: $enabled)
                    .accessibilityIdentifier("ai-enabled")
            }
            .themedSection()
            Section {
                ForEach(catalog.items) { item in
                    providerCard(item)
                        .swipeActions(edge: .leading, allowsFullSwipe: false) {
                            Button(language == .zh ? "设为当前" : "Use") { activate(item.id) }
                            Button(language == .zh ? "编辑" : "Edit") { sheet = .edit(item.id) }
                        }
                        .swipeActions(edge: .trailing, allowsFullSwipe: false) {
                            Button(language == .zh ? "删除" : "Delete", role: .destructive) {
                                pendingDelete = item.id
                            }
                        }
                }
                Button(language == .zh ? "添加供应商" : "Add a provider") {
                    sheet = .add
                }
                .accessibilityIdentifier("add-provider")
            } footer: {
                Text(language == .zh
                     ? "Key 仅保存在这台设备。验证只向供应商发送测试请求，不发送宝宝记录。"
                     : "Keys stay on this device. Checking sends a test request to the provider, not baby records.")
            }
            .themedSection()
        }
        .themedList()
        .navigationTitle(language == .zh ? "AI 助手" : "Assistant")
        .onAppear { reloadCatalog() }
        .onReceive(NotificationCenter.default.publisher(for: UserDefaults.didChangeNotification)) { _ in
            reloadCatalog()
        }
        .onChange(of: enabled) { _, isOn in
            if !isOn { AITasks.shared.cancelAll() }
        }
        .sheet(item: $sheet) { item in
            ProviderConfigSheet(mode: item, catalog: $catalog)
                .adoptedAppearance()
        }
        .sheet(item: $verificationTarget) { item in
            let preview = AIRuntime.verificationPreview(for: item)
            AIConsentSheet(preview: preview) {
                AITasks.shared.run { await desk.verify(item, approved: preview) }
            }
            .adoptedAppearance()
        }
        .confirmationDialog(
            language == .zh ? "删除这个供应商？" : "Delete this provider?",
            isPresented: Binding(get: { pendingDelete != nil }, set: { if !$0 { pendingDelete = nil } }),
            titleVisibility: .visible
        ) {
            Button(language == .zh ? "删除" : "Delete", role: .destructive) {
                if let id = pendingDelete { remove(id) }
            }
            Button(language == .zh ? "取消" : "Cancel", role: .cancel) {}
        }
    }

    private func reloadCatalog() {
        let latest = AIConfigurationCatalog.load()
        if latest != catalog {
            catalog = latest
        }
    }

    private func providerCard(_ item: AIProviderConfiguration) -> some View {
        let phase = desk.phase(for: item)
        return VStack(alignment: .leading, spacing: 6) {
            HStack {
                Text(item.provider.displayName(chinese: language == .zh)).font(.headline)
                if catalog.activeID == item.id {
                    Text(language == .zh ? "当前" : "Current")
                        .font(.caption.weight(.semibold))
                        .padding(.horizontal, 8)
                        .padding(.vertical, 2)
                        .background(Color.accentColor.opacity(0.15), in: Capsule())
                }
                Spacer()
                Menu {
                    Button(language == .zh ? "设为当前" : "Use") { activate(item.id) }
                    Button(language == .zh ? "编辑" : "Edit") { sheet = .edit(item.id) }
                    Button(language == .zh ? "删除" : "Delete", role: .destructive) { pendingDelete = item.id }
                } label: {
                    Image(systemName: "ellipsis.circle")
                        .frame(width: 44, height: 44)
                }
                .accessibilityIdentifier("provider-menu-\(item.id.uuidString)")
            }
            Text(modelTitle(item))
                .font(.subheadline)
                .foregroundStyle(.secondary)
            Text(status(item, phase: phase))
                .font(.footnote)
                .foregroundStyle(.secondary)
                .accessibilityIdentifier("provider-status-\(item.id.uuidString)")
            if phase == .checking {
                ProgressView()
                    .accessibilityLabel(language == .zh ? "正在验证" : "Checking connection")
            } else if AICredentialState.mayVerify(enabled: true, phase: phase) {
                Button {
                    verificationTarget = item
                } label: {
                    Text(verificationTitle(phase))
                        .frame(minHeight: 44)
                }
                .buttonStyle(.bordered)
                .disabled(!enabled)
                .accessibilityIdentifier("provider-verify-\(item.id.uuidString)")
            }
        }
        .padding(.vertical, 4)
        .accessibilityElement(children: .contain)
    }

    private func modelTitle(_ item: AIProviderConfiguration) -> String {
        AIModelCatalog.choices(for: item.provider).first { $0.rawID == item.model }?.title(chinese: language == .zh) ?? item.model
    }

    private func status(_ item: AIProviderConfiguration, phase: AICredentialPhase) -> String {
        let label: String
        switch phase {
        case .unconfigured: label = language == .zh ? "未保存 Key" : "No API key"
        case .savedUnverified: label = language == .zh ? "未验证" : "Not checked"
        case .checking: label = language == .zh ? "正在验证" : "Checking connection"
        case .verified: label = language == .zh ? "已验证" : "Verified"
        case .rejected: label = language == .zh ? "Key 被拒绝，请检查后重试" : "Key rejected. Check it and retry."
        case .offline: label = language == .zh ? "网络未连接" : "No internet connection"
        case .unavailable: label = language == .zh ? "验证失败" : "Could not verify"
        }
        let last = AIKeyStore.lastFour(account: item.id.uuidString)
        return last.isEmpty ? label : "\(label) ····\(last)"
    }

    private func verificationTitle(_ phase: AICredentialPhase) -> String {
        if phase == .savedUnverified { return language == .zh ? "验证连接" : "Verify connection" }
        return language == .zh ? "重新验证" : "Retry check"
    }

    private func activate(_ id: UUID) {
        AITasks.shared.cancelAll()
        let next = AIConfigurationCatalog.load().activating(id)
        next.save()
        catalog = next
    }

    private func remove(_ id: UUID) {
        AITasks.shared.cancelAll()
        desk.invalidateVerification(id)
        AIKeyStore.delete(account: id.uuidString)
        let next = AIConfigurationCatalog.load().deleting(id)
        next.save()
        catalog = next
        pendingDelete = nil
    }
}

private enum ProviderSheet: Identifiable {
    case add
    case edit(UUID)
    var id: String {
        switch self {
        case .add: return "add"
        case .edit(let id): return id.uuidString
        }
    }
}

private struct ProviderConfigSheet: View {
    let mode: ProviderSheet
    @Binding var catalog: AIConfigurationCatalog
    @Environment(\.dismiss) private var dismiss
    @EnvironmentObject private var desk: AIDesk
    @AppStorage(AppLanguage.storageKey) private var languageRaw = AppLanguage.storedDefault.rawValue
    @State private var provider: AIProviderID
    @State private var model: String
    @State private var draft = ""
    @State private var choosing = true
    @State private var keySaveFailed = false

    init(mode: ProviderSheet, catalog: Binding<AIConfigurationCatalog>) {
        self.mode = mode
        _catalog = catalog
        switch mode {
        case .add:
            _provider = State(initialValue: .deepseek)
            _model = State(initialValue: AIModelCatalog.defaultID(for: .deepseek))
            _choosing = State(initialValue: true)
        case .edit(let id):
            let item = catalog.wrappedValue.items.first { $0.id == id }
            _provider = State(initialValue: item?.provider ?? .deepseek)
            _model = State(initialValue: item?.model ?? AIModelCatalog.defaultID(for: .deepseek))
            _choosing = State(initialValue: false)
        }
    }

    private var language: ResolvedLanguage {
        (AppLanguage(rawValue: languageRaw) ?? .zhHans).resolved()
    }

    var body: some View {
        NavigationStack {
            Form {
                if choosing {
                    Section {
                        providerButton(.deepseek, language == .zh ? "对话接口" : "Chat API")
                        providerButton(.kimiAI, "api.moonshot.ai")
                        providerButton(.kimiCN, "api.moonshot.cn")
                    }
                    .themedSection()
                } else {
                    Section {
                        Picker(language == .zh ? "模型" : "Model", selection: $model) {
                            ForEach(AIModelCatalog.choices(for: provider)) { choice in
                                Text(choice.title(chinese: language == .zh)).tag(choice.rawID)
                            }
                        }
                        .accessibilityIdentifier("ai-model")
                        SecureField(language == .zh ? "API Key" : "API key", text: $draft)
                            .accessibilityIdentifier("ai-key-field")
                        if keySaveFailed {
                            Text(language == .zh ? "无法将 Key 保存到钥匙串，请解锁设备后重试。" : "Couldn't save the API key to the Keychain. Unlock your device and try again.")
                                .font(.footnote)
                                .foregroundStyle(.red)
                        }
                        Button(language == .zh ? "保存在这台设备" : "Save on this device") { save() }
                            .disabled(draft.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty && modeID == nil)
                            .accessibilityIdentifier("ai-save-key")
                    }
                    .themedSection()
                }
            }
            .themedList()
            .navigationTitle(choosing ? (language == .zh ? "添加供应商" : "Add a provider") : provider.displayName(chinese: language == .zh))
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .cancellationAction) {
                    Button(language == .zh ? "取消" : "Cancel") { dismiss() }
                }
            }
        }
    }

    private var modeID: UUID? {
        if case .edit(let id) = mode { return id }
        return nil
    }

    private func providerButton(_ item: AIProviderID, _ detail: String) -> some View {
        Button {
            provider = item
            model = AIModelCatalog.defaultID(for: item)
            choosing = false
        } label: {
            VStack(alignment: .leading, spacing: 2) {
                Text(item.displayName(chinese: language == .zh))
                Text(detail).font(.footnote).foregroundStyle(.secondary)
            }
        }
        .accessibilityIdentifier("provider-\(item.rawValue)")
    }

    private func save() {
        keySaveFailed = false
        let trimmed = draft.trimmingCharacters(in: .whitespacesAndNewlines)
        let id = modeID ?? UUID()
        if !trimmed.isEmpty {
            guard AIKeyStore.save(trimmed, account: id.uuidString) else {
                keySaveFailed = true
                return
            }
        }
        var next = AIConfigurationCatalog.load()
        if let index = next.items.firstIndex(where: { $0.id == id }) {
            next.items[index].model = AIModelCatalog.resolve(model, for: provider)
        } else if !trimmed.isEmpty {
            next.items.append(AIProviderConfiguration(id: id, provider: provider, model: model))
            if next.activeID == nil { next.activeID = id }
        } else {
            return
        }
        next.save()
        catalog = next
        desk.invalidateVerification(id)
        dismiss()
    }
}
