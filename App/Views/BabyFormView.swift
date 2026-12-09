import SwiftUI
import UIKit
import PhotosUI
import ImageIO
import CoreData
import BabyLogKit

/// Add a baby (`baby == nil`) or edit one. Saves itself, then calls `onSave` with the saved baby.
struct BabyFormView: View {
    let baby: Baby?
    let onSave: (Baby) -> Void
    /// A sheet needs its own stack. A page already pushed on 宝宝 must not add a second one.
    var embedsNavigation = true

    @Environment(\.dismiss) private var dismiss
    @Environment(\.managedObjectContext) private var context
    @Environment(\.persistence) private var persistence
    @Environment(\.uiLanguage) private var language

    @State private var name: String
    @State private var birthDate: Date
    @State private var hasClock: Bool
    @State private var birthClock: Date
    @State private var timeZoneID: String
    @State private var gender: String
    @State private var photo: PhotosPickerItem?
    @State private var pendingImage: UIImage?
    @State private var isLoadingPhoto = false
    @State private var savedAvatarTarget: NSManagedObjectID?
    @State private var existingImage: UIImage?
    @State private var removePhoto = false
    @State private var confirmDelete = false
    @State private var persistenceError: String?

    init(baby: Baby?, embedsNavigation: Bool = true, onSave: @escaping (Baby) -> Void) {
        self.baby = baby
        self.embedsNavigation = embedsNavigation
        self.onSave = onSave
        _name = State(initialValue: baby?.name ?? "")
        _existingImage = State(initialValue: (baby?.uuid).flatMap(BabyAvatarStore.image(for:)))
        _birthDate = State(initialValue: baby?.birthDate ?? Date.now)
        let clock = baby?.birthClock
        _hasClock = State(initialValue: clock?.isEmpty == false)
        _birthClock = State(initialValue: Self.clockDate(clock) ?? Date.now)
        _timeZoneID = State(initialValue: baby?.birthTimeZoneID ?? "Asia/Shanghai")
        _gender = State(initialValue: baby?.genderRaw ?? "")
    }

    private static func clockDate(_ text: String?) -> Date? {
        guard let text else { return nil }
        let parts = text.split(separator: ":").compactMap { Int($0) }
        guard parts.count == 2 else { return nil }
        return civilCalendar.date(from: DateComponents(year: 2020, month: 1, day: 1, hour: parts[0], minute: parts[1]))
    }

    private static var civilCalendar: Calendar {
        var calendar = Calendar(identifier: .gregorian)
        calendar.timeZone = .current
        return calendar
    }

    private var latestBirthDate: Date {
        Self.civilCalendar.date(byAdding: .year, value: 1, to: .now) ?? .now
    }

    private var trimmedName: String {
        name.trimmingCharacters(in: .whitespacesAndNewlines)
    }

    private var canEditBaby: Bool {
        guard let baby else { return true }
        return persistence.canEdit(baby)
    }

    private var canDelete: Bool {
        guard let baby else { return false }
        return !persistence.isInSharedStore(baby)
    }

    private var formattedBirthClock: String? {
        guard hasClock else { return nil }
        let parts = Self.civilCalendar.dateComponents([.hour, .minute], from: birthClock)
        return String(format: "%02d:%02d", parts.hour ?? 0, parts.minute ?? 0)
    }

    private var hasUnsavedChanges: Bool {
        guard canEditBaby else { return false }
        if pendingImage != nil || removePhoto { return true }
        guard let baby else {
            return !trimmedName.isEmpty || !gender.isEmpty || hasClock
        }
        return name != (baby.name ?? "")
            || gender != (baby.genderRaw ?? "")
            || formattedBirthClock != baby.birthClock
            || timeZoneID != (baby.birthTimeZoneID ?? "Asia/Shanghai")
            || !Self.civilCalendar.isDate(birthDate, inSameDayAs: baby.birthDate ?? birthDate)
    }

    var body: some View {
        if embedsNavigation {
            NavigationStack { editor }
                .interactiveDismissDisabled(hasUnsavedChanges)
        } else {
            editor
        }
    }

    private var editor: some View {
        Form {
            if !canEditBaby {
                Section {
                    Text(language == .zh ? "此宝宝为只读共享，仅可查看资料。" : "This shared baby is view-only.")
                        .font(.footnote)
                        .foregroundStyle(.secondary)
                }
                .themedSection()
            }
            avatarSection
                .disabled(!canEditBaby)
            Section {
                TextField(UICopy.t(.babyName, language), text: $name,
                          prompt: Text(UICopy.t(.babyName, language)).foregroundColor(.secondary))
                    .textInputAutocapitalization(.words)
                    .accessibilityIdentifier("baby-name")
                DatePicker(
                        UICopy.t(.birthday, language),
                        selection: $birthDate,
                        in: ...latestBirthDate,
                        displayedComponents: .date
                    )
                    .environment(\.calendar, Self.civilCalendar)
                    Picker(language == .zh ? "性别" : "Sex", selection: $gender) {
                        Text(language == .zh ? "未设置" : "Not set").tag("")
                        Text(language == .zh ? "女" : "Female").tag("female")
                        Text(language == .zh ? "男" : "Male").tag("male")
                    }
                    Toggle(language == .zh ? "填写出生时刻" : "Add a birth time", isOn: $hasClock)
                    if hasClock {
                        DatePicker(language == .zh ? "时刻" : "Time", selection: $birthClock, displayedComponents: .hourAndMinute)
                            .environment(\.calendar, Self.civilCalendar)
                        Picker(language == .zh ? "时区" : "Time zone", selection: $timeZoneID) {
                            Text("Asia/Shanghai").tag("Asia/Shanghai")
                            Text("Asia/Hong_Kong").tag("Asia/Hong_Kong")
                            Text("Asia/Taipei").tag("Asia/Taipei")
                            Text("UTC").tag("UTC")
                        }
                    }
                    cultureSection
                }
                .disabled(!canEditBaby)
                .themedSection()

                if let id = baby?.uuid {
                    Section {
                        BabyRelationLink(babyID: id, babyName: trimmedName.isEmpty ? (baby?.displayName ?? "") : trimmedName)
                    }
                    .themedSection()
                }

                if canDelete {
                    Section {
                        Button(role: .destructive) {
                            confirmDelete = true
                        } label: {
                            Text(UICopy.t(.deleteBaby, language)).themedDestructive()
                        }
                    }
                    .themedSection()
                }
            }
            .themedList()
            .navigationTitle(baby == nil
                ? (language == .zh ? "添加宝宝" : "Add a baby")
                : (language == .zh ? "编辑宝宝" : "Edit baby"))
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                if embedsNavigation {
                    ToolbarItem(placement: .cancellationAction) {
                        Button(UICopy.t(.cancel, language)) { dismiss() }
                            .accessibilityIdentifier("baby-form-cancel")
                    }
                }
                ToolbarItem(placement: .confirmationAction) {
                    Button(UICopy.t(.save, language)) { save() }
                        .fontWeight(.semibold)
                        .disabled(!canEditBaby || trimmedName.isEmpty || isLoadingPhoto)
                        .accessibilityIdentifier("baby-form-save")
                }
            }
            .confirmationDialog(
                language == .zh
                    ? "删除\(baby?.displayName ?? "这个宝宝")？"
                    : "Delete \(baby?.displayName ?? "this baby")?",
                isPresented: $confirmDelete,
                titleVisibility: .visible
            ) {
                Button(language == .zh ? "删除全部" : "Delete everything", role: .destructive) { deleteBaby() }
                Button(UICopy.t(.cancel, language), role: .cancel) {}
            } message: {
                Text(UICopy.t(.deleteBabyBody, language))
            }
            .alert(language == .zh ? "无法保存更改" : "Couldn't save changes",
                   isPresented: Binding(get: { persistenceError != nil }, set: { if !$0 { persistenceError = nil } })) {
                Button(language == .zh ? "好" : "OK", role: .cancel) {}
            } message: {
                Text(persistenceError ?? "")
            }
    }

    private var avatarSection: some View {
        let preview = removePhoto ? nil : (pendingImage ?? existingImage)
        return Section {
            HStack {
                Spacer(minLength: 0)
                VStack(spacing: 12) {
                    BabyAvatar(image: preview, size: 72)
                    PhotosPicker(selection: $photo, matching: .images) {
                        Label(
                            preview == nil
                                ? (language == .zh ? "选择头像" : "Choose photo")
                                : (language == .zh ? "更换头像" : "Change photo"),
                            systemImage: "photo"
                        )
                        .frame(minHeight: 44)
                    }
                    .buttonStyle(.borderless)
                    .accessibilityIdentifier("baby-avatar-picker")
                    if preview != nil {
                        Button(language == .zh ? "移除头像" : "Remove photo", role: .destructive) {
                            photo = nil
                            pendingImage = nil
                            isLoadingPhoto = false
                            removePhoto = true
                        }
                        .buttonStyle(.borderless)
                        .frame(minHeight: 44)
                        .accessibilityIdentifier("baby-avatar-remove")
                    }
                }
                Spacer(minLength: 0)
            }
        } footer: {
            Text(language == .zh ? "头像仅保存在这台设备。" : "The photo is stored only on this device.")
        }
        .themedSection()
        .onChange(of: photo) { _, item in
            guard let item else { return }
            isLoadingPhoto = true
            Task {
                defer { if photo == item { isLoadingPhoto = false } }
                do {
                    guard let data = try await item.loadTransferable(type: Data.self),
                          let source = CGImageSourceCreateWithData(data as CFData, nil),
                          let thumbnail = CGImageSourceCreateThumbnailAtIndex(source, 0, [
                              kCGImageSourceCreateThumbnailFromImageAlways: true,
                              kCGImageSourceCreateThumbnailWithTransform: true,
                              kCGImageSourceThumbnailMaxPixelSize: 640
                          ] as CFDictionary) else {
                        throw CocoaError(.fileReadCorruptFile)
                    }
                    guard photo == item else { return }
                    pendingImage = UIImage(cgImage: thumbnail)
                    removePhoto = false
                    // Allow reselecting the identical image, including after a failed import.
                    photo = nil
                    isLoadingPhoto = false
                } catch {
                    guard photo == item else { return }
                    photo = nil
                    isLoadingPhoto = false
                    persistenceError = language == .zh ? "无法读取这张照片，请换一张重试。" : "Couldn't open this photo. Try another one."
                }
            }
        }
    }

    private func save() {
        guard canEditBaby else { return }
        let trimmed = trimmedName
        guard !trimmed.isEmpty else { return }
        let existingID = savedAvatarTarget ?? baby?.objectID
        let birthday = birthDate
        let savedGender = gender.isEmpty ? nil : gender
        let savedZone = timeZoneID
        let parts = Self.civilCalendar.dateComponents([.hour, .minute], from: birthClock)
        let savedClock = hasClock ? String(format: "%02d:%02d", parts.hour ?? 0, parts.minute ?? 0) : nil
        do {
            let savedID = try context.performIsolatedWrite { writer in
                let saved: Baby
                if let existingID {
                    saved = try writer.savedRecord(existingID, as: Baby.self)
                    saved.name = trimmed
                    saved.birthDate = birthday
                } else {
                    saved = Baby.create(name: trimmed, birthDate: birthday, in: writer)
                    try writer.obtainPermanentIDs(for: [saved])
                }
                saved.genderRaw = savedGender
                saved.birthTimeZoneID = savedZone
                saved.birthClock = savedClock
                return saved.objectID
            }
            let saved = try context.savedRecord(savedID, as: Baby.self)
            savedAvatarTarget = savedID
            if removePhoto || pendingImage != nil {
                guard let uuid = saved.uuid else { throw CocoaError(.fileWriteUnknown) }
                if removePhoto {
                    try BabyAvatarStore.remove(id: uuid)
                } else if let pendingImage {
                    try BabyAvatarStore.save(pendingImage, for: uuid)
                }
            }
            Haptics.success()
            onSave(saved)
            dismiss()
        } catch {
            persistenceError = error.localizedDescription
        }
    }

    private var cultureSection: some View {
        // Both pickers represent what was written on the birth record, not a moment to convert to a different time zone.
        let parts = Self.civilCalendar.dateComponents([.year, .month, .day], from: birthDate)
        let clock = Self.civilCalendar.dateComponents([.hour, .minute], from: birthClock)
        let profile = BabyCulture.profile(
            year: parts.year ?? 1,
            month: parts.month ?? 1,
            day: parts.day ?? 1,
            hour: hasClock ? clock.hour : nil,
            minute: hasClock ? clock.minute : nil,
            timeZoneID: timeZoneID
        )
        return Group {
            Text(profile.lunar)
            Text(language == .zh ? "生肖 \(profile.zodiac) · 星座 \(profile.sign)" : "\(profile.zodiac) · \(profile.sign)")
            Text(language == .zh ? "八字 \(profile.year) \(profile.month) \(profile.day) \(profile.hour ?? "时柱未提供")" : "\(profile.year) \(profile.month) \(profile.day) \(profile.hour ?? "hour not provided")")
            Text(BabyCulture.algorithm)
                .font(.caption)
                .foregroundStyle(.secondary)
            Text(language == .zh ? "这是历法显示，不是运势或健康建议。不是真太阳时。" : "Calendar display only. Not fortune or health advice. Not true solar time.")
                .font(.caption)
                .foregroundStyle(.secondary)
        }
    }

    private func deleteBaby() {
        guard let baby, canDelete else { return }
        let id = baby.objectID
        let uuid = baby.uuid
        do {
            let nextSelectedID: UUID? = try context.performIsolatedWrite { writer in
                writer.delete(try writer.savedRecord(id, as: Baby.self))
                let remaining = try writer.fetch(Baby.lblAllByCreation())
                return remaining.first(where: { $0.objectID != id && !$0.isDeleted })?.uuid
            }
            if let uuid {
                try? AIDesk.shared.removeHistory(for: uuid)
                try? BabyAvatarStore.remove(id: uuid)
                ReminderSettingsStore().remove(babyID: uuid)
                OneShotRecordReminder.cancelAll(forBabyID: uuid)
                let relationStore = CaregiverRelationStore()
                relationStore.clear(managerID: relationStore.managerID(), babyID: uuid)
                let existingLayout = UserDefaults.standard.string(forKey: HomeLayoutStore.storageKey)
                let updatedLayout = HomeLayoutStore.remove(babyID: uuid, from: existingLayout.map { Data($0.utf8) })
                UserDefaults.standard.set(String(decoding: updatedLayout, as: UTF8.self), forKey: HomeLayoutStore.storageKey)
                if UserDefaults.standard.string(forKey: Prefs.selectedBabyID) == uuid.uuidString {
                    UserDefaults.standard.set(nextSelectedID?.uuidString ?? "", forKey: Prefs.selectedBabyID)
                }
            }
            dismiss()
        } catch {
            persistenceError = error.localizedDescription
        }
    }
}

#Preview("Add") {
    BabyFormView(baby: nil) { _ in }
        .previewEnvironment()
}

#Preview("Edit") {
    BabyFormView(baby: PreviewData.baby) { _ in }
        .previewEnvironment()
}
