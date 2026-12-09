import SwiftUI
import BabyLogKit

struct AIChatHistoryView: View {
    let babyID: UUID
    let chinese: Bool
    @EnvironmentObject private var desk: AIDesk
    @Environment(\.dismiss) private var dismiss
    @State private var renameID: UUID?
    @State private var renameText = ""
    @State private var deleteID: UUID?
    @State private var renamePresented = false
    @State private var deletePresented = false
    @State private var resetUnavailablePresented = false

    private func title(_ thread: AIChatThread) -> String {
        if let title = thread.customTitle { return title }
        if let first = thread.messages.first(where: { $0.role == .user }) {
            let preview = first.text.split(whereSeparator: { $0.isWhitespace }).joined(separator: " ")
            if !preview.isEmpty { return String(preview.prefix(48)) }
        }
        return chinese ? "新对话" : "New chat"
    }

    var body: some View {
        NavigationStack {
            List {
                if desk.historyUnavailable(for: babyID) {
                    Section {
                        Button(chinese ? "历史会话暂不可用，点此重试" : "History unavailable. Tap to retry.") {
                            desk.loadHistory(for: babyID)
                        }
                        Button(chinese ? "重置损坏的历史记录" : "Reset corrupted chat history", role: .destructive) {
                            resetUnavailablePresented = true
                        }
                    }
                    .themedSection()
                }
                Section {
                    ForEach(desk.sessions(for: babyID)) { thread in
                        HStack {
                            Button {
                                desk.selectConversation(thread.id, for: babyID)
                                if !desk.historyUnavailable(for: babyID) { dismiss() }
                            } label: {
                                HStack {
                                    VStack(alignment: .leading, spacing: 3) {
                                        Text(title(thread)).lineLimit(2)
                                        if thread.updatedAt != .distantPast {
                                            Text(thread.updatedAt, format: .dateTime.month().day().hour().minute())
                                                .font(.caption).foregroundStyle(.secondary)
                                        }
                                    }
                                    Spacer()
                                    if desk.thread(for: babyID).id == thread.id {
                                        Image(systemName: "checkmark").foregroundStyle(.tint)
                                            .accessibilityLabel(chinese ? "当前对话" : "Current chat")
                                    }
                                }
                                .contentShape(Rectangle())
                                .frame(minHeight: 44)
                            }
                            .buttonStyle(.plain)
                            .accessibilityIdentifier("chat-history-select")
                            Menu {
                                Button(chinese ? "重命名" : "Rename", systemImage: "pencil") {
                                    renameID = thread.id; renameText = title(thread); renamePresented = true
                                }
                                Button(role: .destructive) {
                                    deleteID = thread.id; deletePresented = true
                                } label: { Label(chinese ? "删除对话" : "Delete chat", systemImage: "trash") }
                            } label: {
                                Image(systemName: "ellipsis.circle")
                                    .frame(width: 44, height: 44)
                                    .accessibilityLabel(chinese ? "对话选项" : "Conversation options")
                            }
                            .accessibilityIdentifier("chat-history-options")
                        }
                    }
                }
                .themedSection()
            }
            .themedList()
            .navigationTitle(chinese ? "历史会话" : "Chat history")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .cancellationAction) { Button(chinese ? "关闭" : "Close") { dismiss() } }
                ToolbarItem(placement: .primaryAction) {
                    Button {
                        desk.createConversation(for: babyID)
                        if !desk.historyUnavailable(for: babyID) { dismiss() }
                    } label: { Label(chinese ? "新对话" : "New chat", systemImage: "square.and.pencil") }
                    .accessibilityIdentifier("chat-history-new")
                }
            }
            .onAppear { desk.loadHistory(for: babyID) }
            .alert(chinese ? "重命名对话" : "Rename chat", isPresented: $renamePresented) {
                TextField(chinese ? "对话名称" : "Chat name", text: $renameText)
                Button(chinese ? "取消" : "Cancel", role: .cancel) {}
                Button(chinese ? "完成" : "Done") {
                    if let id = renameID { desk.renameConversation(id, for: babyID, to: renameText) }
                }
            }
            .confirmationDialog(chinese ? "删除这段对话？" : "Delete this chat?", isPresented: $deletePresented,
                                titleVisibility: .visible) {
                Button(chinese ? "删除对话" : "Delete chat", role: .destructive) {
                    if let id = deleteID { desk.deleteConversation(id, for: babyID) }
                }
                Button(chinese ? "取消" : "Cancel", role: .cancel) {}
            } message: {
                Text(chinese ? "仅删除对话，不会删除宝宝记录。" : "Only this conversation will be deleted. Baby records are kept.")
            }
            .confirmationDialog(chinese ? "重置损坏的会话历史？" : "Reset corrupted chat history?", isPresented: $resetUnavailablePresented,
                                titleVisibility: .visible) {
                Button(chinese ? "重置历史" : "Reset history", role: .destructive) {
                    desk.resetUnavailableHistory(for: babyID)
                }
                Button(chinese ? "取消" : "Cancel", role: .cancel) {}
            } message: {
                Text(chinese ? "仅清除无法读取的本地会话文件，不会影响宝宝护理记录。" : "Only the unreadable local chat archive is cleared. Baby records are kept.")
            }
        }
    }
}
