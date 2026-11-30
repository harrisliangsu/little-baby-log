import BabyLogKit
import Combine
import Foundation
import SwiftUI
import UIKit

/// Avatar bytes stay on this device, named by the baby id. Cancel never calls save.
enum BabyAvatarStore {
    static let didChange = Notification.Name("BabyAvatarStore.didChange")

    private static let directory: URL = {
        var folder = URL.applicationSupportDirectory.appendingPathComponent("BabyAvatars", isDirectory: true)
        // Also exclude the legacy folder on first use after upgrading.
        if FileManager.default.fileExists(atPath: folder.path) {
            try? excludeFromBackup(&folder)
        }
        return folder
    }()

    private static func excludeFromBackup(_ folder: inout URL) throws {
        var values = URLResourceValues()
        values.isExcludedFromBackup = true
        try folder.setResourceValues(values)
    }

    private static func url(for id: UUID) -> URL {
        directory.appendingPathComponent(id.uuidString + ".jpg")
    }

    static func image(for id: UUID) -> UIImage? {
        guard let data = try? Data(contentsOf: url(for: id)) else { return nil }
        return UIImage(data: data)
    }

    static func save(_ image: UIImage, for id: UUID) throws {
        guard let data = image.jpegData(compressionQuality: 0.78) else {
            throw CocoaError(.fileWriteInapplicableStringEncoding)
        }
        var folder = directory
        try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
        try excludeFromBackup(&folder)
        try data.write(to: url(for: id), options: .atomic)
        NotificationCenter.default.post(name: didChange, object: id)
    }

    static func remove(id: UUID) throws {
        do {
            try FileManager.default.removeItem(at: url(for: id))
        } catch let error as CocoaError where error.code == .fileNoSuchFile || error.code == .fileReadNoSuchFile {
            // A missing photo is already removed.
        }
        NotificationCenter.default.post(name: didChange, object: id)
    }
}

/// Shared decorative rendering. VoiceOver reads the adjacent baby's name instead.
struct BabyAvatar: View {
    var image: UIImage?
    var size: CGFloat
    @Environment(\.appTheme) private var theme

    var body: some View {
        Group {
            if let image {
                Image(uiImage: image).resizable().scaledToFill()
            } else {
                Circle()
                    .fill(theme.accent.opacity(0.12))
                    .overlay {
                        Image(systemName: "face.smiling")
                            .font(.system(size: size * 0.45, weight: .medium))
                            .foregroundStyle(theme.accent)
                    }
            }
        }
        .frame(width: size, height: size)
        .clipShape(Circle())
        .overlay { Circle().strokeBorder(theme.accent.opacity(0.15), lineWidth: 1) }
        .accessibilityHidden(true)
    }
}

struct SavedBabyAvatar: View {
    var id: UUID?
    var size: CGFloat
    @State private var loaded: (id: UUID, image: UIImage?)?

    var body: some View {
        BabyAvatar(image: loaded?.id == id ? loaded?.image : nil, size: size)
            .onChange(of: id, initial: true) { _, updatedID in reload(updatedID) }
            .onReceive(NotificationCenter.default.publisher(for: BabyAvatarStore.didChange)) { update in
                if let changed = update.object as? UUID, changed == id { reload(changed) }
            }
    }

    private func reload(_ id: UUID?) {
        loaded = id.map { ($0, BabyAvatarStore.image(for: $0)) }
    }
}

/// Match the existing English age granularity while using the app language, not the device locale.
enum BabyProfileAge {
    static func description(birthDate: Date, language: ResolvedLanguage, now: Date = .now, calendar: Calendar = .current) -> String {
        guard language == .zh else {
            return BabyAge.description(birthDate: birthDate, now: now, calendar: calendar)
        }

        let birthday = calendar.startOfDay(for: birthDate)
        let today = calendar.startOfDay(for: now)
        if birthday > today {
            let days = calendar.dateComponents([.day], from: today, to: birthday).day ?? 0
            return "距预产期还有\(days)天"
        }
        let age = calendar.dateComponents([.year, .month, .day], from: birthday, to: today)
        let years = age.year ?? 0
        let months = age.month ?? 0
        let days = age.day ?? 0
        if years > 0 { return "\(years)岁" + (months > 0 ? "\(months)个月" : "") }
        let weeks = days / 7
        if months > 0 { return "\(months)个月" + (weeks > 0 ? "\(weeks)周" : "") }
        if days == 0 { return "今天出生" }
        if weeks == 0 { return "出生\(days)天" }
        let remainder = days % 7
        return "\(weeks)周" + (remainder > 0 ? "\(remainder)天" : "")
    }
}
