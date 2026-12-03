import Foundation

/// A body tap shows the related history, whereas the explicit Log action opens a draft. Neither writes.
public enum ReminderTapRouting {
    public static func destination(info: [String: String], openRecord: Bool) -> DeepLink {
        let baby = info[ReminderUserInfoKey.babyID].flatMap(UUID.init(uuidString:))
        // A damaged/legacy payload must never open a form against the wrong selected baby.
        guard let baby, let raw = info[ReminderUserInfoKey.card], let card = HomeCard(rawValue: raw) else {
            return .today(babyID: baby)
        }
        return openRecord ? .start(card, babyID: baby) : .timeline(card, babyID: baby)
    }
}
