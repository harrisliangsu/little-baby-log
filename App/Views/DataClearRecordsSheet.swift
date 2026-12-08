import BabyLogKit
import CoreData
import SwiftUI

struct DataClearRecordsEntry: View {
    let baby: Baby?
    let language: ResolvedLanguage
    @State private var target: Target?

    private struct Target: Identifiable {
        let id: NSManagedObjectID
        let uuid: UUID
    }

    var body: some View {
        Button {
            guard let baby, let uuid = baby.uuid, !baby.objectID.isTemporaryID else { return }
            target = Target(id: baby.objectID, uuid: uuid)
        } label: {
            Label(language == .zh ? "清空记录" : "Clear records", systemImage: "trash")
        }
        .disabled(baby?.uuid == nil)
        .accessibilityIdentifier("settings-clear-records")
        .onChange(of: baby?.objectID) { _, _ in target = nil }
        .sheet(item: $target) { chosen in
            DataClearRecordsSheet(babyID: chosen.id, uuid: chosen.uuid, language: language)
                .adoptedAppearance()
        }
    }
}

private struct DataClearRecordsSheet: View {
    let babyID: NSManagedObjectID
    let uuid: UUID
    let language: ResolvedLanguage

    @Environment(\.persistence) private var store
    @Environment(PersistenceGate.self) private var gate
    @Environment(\.dismiss) private var dismiss
    @AppStorage(Prefs.selectedBabyID) private var selectedBabyID = ""
    @State private var preview: RecordClearPreview?
    @State private var selected: Set<RecordClearGroup> = []
    @State private var confirm = false
    @State private var busy = false
    @State private var message: String?

    private var zh: Bool { language == .zh }
    private var count: Int { selected.reduce(0) { $0 + (preview?.count($1) ?? 0) } }
    private var all: Bool { !(preview?.groups.isEmpty ?? true) && selected == Set(preview?.groups ?? []) }
    private var confirmingText: String {
        let name = preview?.babyName ?? ""
        let groups = all ? (zh ? "全部记录" : "All records") : (preview?.groups ?? [])
            .filter { selected.contains($0) }.map(title).joined(separator: zh ? "、" : ", ")
        return zh
            ? "将永久删除本机「\(name)」的 \(count) 条记录（\(groups)），并重建干净的本地数据库。此操作不会删除 iCloud 云端数据；日后若重新开启 iCloud 同步，云端未删除的旧记录可能会同步回本机。"
            : "Permanently delete \(count) local records for \(name) (\(groups)) and rebuild a clean local database? This does not delete iCloud data; if you turn iCloud sync back on later, cloud records may sync back to this device."
    }

    var body: some View {
        NavigationStack {
            Form {
                if let message {
                    Section { Text(message).accessibilityIdentifier("clear-records-status") }
                }
                if let preview {
                    Section {
                        if preview.total == 0 {
                            Text(zh ? "没有可清空的记录" : "No records to clear").foregroundStyle(.secondary)
                        } else {
                            row(zh ? "全部记录" : "All records", preview.total, all) {
                                selected = all ? [] : Set(preview.groups)
                            }
                            .accessibilityIdentifier("clear-records-all")
                        }
                    } header: {
                        Text(preview.babyName)
                    }
                    if preview.total > 0 {
                        Section {
                            ForEach(preview.groups, id: \.self) { group in
                                row(title(group), preview.count(group), selected.contains(group)) {
                                    if !selected.insert(group).inserted { selected.remove(group) }
                                }
                            }
                        } footer: {
                            Text(zh
                                 ? "保留宝宝资料、提醒和设置，不影响其他宝宝。清空后会重建本地数据库以避免同步删除云端记录；日后重开 iCloud 时，云端已有记录可能会重新同步回本机。"
                                 : "Profiles, reminders, settings and other babies are kept. The local store is rebuilt after clearing so deletions are never pushed to iCloud; re-enabling iCloud later may pull cloud records back.")
                        }
                    }
                } else if busy {
                    ProgressView()
                } else if !store.isCloudSyncEnabled {
                    Button(zh ? "重新加载" : "Reload") { Task { await reload() } }
                }
            }
            .themedList()
            .navigationTitle(zh ? "清空记录" : "Clear records")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .cancellationAction) {
                    Button(zh ? "关闭" : "Close") { dismiss() }.disabled(busy)
                }
                ToolbarItem(placement: .confirmationAction) {
                    Button(role: .destructive) { confirm = true } label: {
                        Text(zh ? "清空" : "Clear")
                    }
                    .disabled(count == 0 || busy)
                    .accessibilityIdentifier("clear-records-review")
                }
            }
            .disabled(busy)
            .interactiveDismissDisabled(busy)
            .alert(zh ? "确认清空记录？" : "Clear selected records?", isPresented: $confirm) {
                Button(zh ? "取消" : "Cancel", role: .cancel) {}
                Button(zh ? "永久删除" : "Delete permanently", role: .destructive) {
                    Task { await commit() }
                }
            } message: {
                Text(confirmingText)
            }
            .task { await reload() }
        }
    }

    private func row(_ name: String, _ number: Int, _ checked: Bool, action: @escaping () -> Void) -> some View {
        Button(action: action) {
            HStack {
                Image(systemName: checked ? "checkmark.circle.fill" : "circle")
                    .foregroundStyle(checked ? Color.accentColor : Color.secondary)
                    .accessibilityHidden(true)
                Text(name).foregroundStyle(.primary)
                Spacer()
                Text(number.formatted()).foregroundStyle(.secondary).monospacedDigit()
            }
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .accessibilityElement(children: .combine)
        .accessibilityAddTraits(checked ? .isSelected : [])
    }

    private func title(_ group: RecordClearGroup) -> String {
        switch group {
        case .kind(.diaper): return zh ? "尿布（大小便、换片）" : "Diapers (wet, dirty and changes)"
        case .kind(.bottle): return zh ? "奶粉" : "Formula"
        case .kind(let kind): return UICopy.kind(kind, language)
        case .expressedMilk: return zh ? "瓶喂母乳" : "Expressed milk"
        case .otherBottle: return zh ? "其他瓶喂" : "Other bottle feeds"
        case .unrecognized: return zh ? "未分类记录" : "Unclassified records"
        }
    }

    private var matchesSelectedBaby: Bool {
        selectedBabyID.isEmpty || selectedBabyID == uuid.uuidString
    }

    @MainActor
    private func reload(keeping status: String? = nil) async {
        preview = nil
        selected = []
        message = status
        busy = true
        defer { busy = false }
        guard matchesSelectedBaby else { dismiss(); return }
        guard !store.isCloudSyncEnabled else {
            message = zh ? "此功能仅适用于本机记录，不能清空 iCloud 同步记录。" : "This action is for local records only, not iCloud-synced records."
            return
        }
        do {
            preview = try await RecordClear.preview(babyID: babyID, in: store)
        } catch {
            message = zh ? "暂时无法读取记录。请重试。" : "Could not read the records. Try again."
        }
    }

    @MainActor
    private func commit() async {
        guard !busy, let preview, count > 0 else { return }
        guard matchesSelectedBaby else { dismiss(); return }
        let scope: RecordClear.Scope = all ? .all : .groups(selected)
        busy = true
        do {
            let deleted = try await RecordClear.apply(preview, scope: scope, in: store)
            UserDefaults.standard.removeObject(forKey: "lastImportBatchID")
            try gate.rebuildCleanLocalStore()
            busy = false
            dismiss()
            _ = deleted
        } catch RecordClear.Failure.stalePreview {
            await reload(keeping: zh ? "记录已变化，未删除任何记录。请重新选择。" : "The records changed. Nothing was deleted. Review your selection again.")
        } catch {
            await reload(keeping: zh ? "清空未完成或本地库隔离重建失败，请重试。" : "Clearing or local store rebuild did not finish. Please try again.")
        }
    }
}
