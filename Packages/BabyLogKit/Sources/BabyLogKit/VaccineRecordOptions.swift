import Foundation

/// Only a saved, explicitly linked dose counts as recorded for a schedule key.
/// Free-text logs, informational starting ages and the reference date never imply vaccination.
public enum VaccineRecordOptions {
    public static func coverage(cityName: String, outsideChina: Bool) -> VaccineCity {
        guard !outsideChina else { return .national }
        switch cityName.trimmingCharacters(in: .whitespacesAndNewlines).lowercased() {
        case "杭州", "杭州市", "hangzhou": return .hangzhou
        case "东莞", "东莞市", "dongguan": return .dongguan
        default: return .national
        }
    }

    public static func doses(cityName: String, outsideChina: Bool, birthDate: Date?,
                             recordedIDs: Set<String>, preserving current: String? = nil,
                             today: Date = .now) -> [VaccinePlannedDose] {
        guard !outsideChina, let birthDate, birthDate <= today else { return [] }
        var excluded = recordedIDs
        if let current { excluded.remove(current) }
        return VaccineCatalog(city: coverage(cityName: cityName, outsideChina: false))
            .plannedDoses(birthDate: birthDate, excluding: excluded)
            .filter { !$0.isStartingAgeOnly }
    }
}
