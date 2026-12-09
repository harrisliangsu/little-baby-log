import Foundation
import XCTest
@testable import BabyLogKit

final class VaccineCatalogTests: XCTestCase {
    private var civilCalendar: Calendar {
        var calendar = Calendar(identifier: .gregorian)
        calendar.timeZone = TimeZone(identifier: "Asia/Shanghai")!
        return calendar
    }

    private func civil(_ year: Int, _ month: Int, _ day: Int, hour: Int = 0) -> Date {
        civilCalendar.date(from: DateComponents(year: year, month: month, day: day, hour: hour))!
    }

    func testStableDoseIDsAndExplicitLinkageAcrossCities() throws {
        let birthday = civil(2026, 4, 20)
        let full = VaccineCatalog().plannedDoses(birthDate: birthday, calendar: civilCalendar)
        XCTAssertEqual(full.filter { !$0.isStartingAgeOnly }.count, 19)
        XCTAssertEqual(full.filter(\.isStartingAgeOnly).count, 2)
        XCTAssertEqual(Set(full.map(\.id)).count, full.count)
        for city in VaccineCity.allCases {
            let linked: Set<String> = ["nip.hepb.1", "nip.polio.2", "乙肝疫苗", "bcg"]
            let remaining = VaccineCatalog(city: city).plannedDoses(birthDate: birthday, excluding: linked,
                                                                  calendar: civilCalendar)
            XCTAssertEqual(remaining.map(\.id), full.map(\.id).filter { !linked.contains($0) })
            XCTAssertTrue(remaining.contains { $0.id == "nip.bcg.1" })
            XCTAssertTrue(remaining.contains { $0.id == "nip.polio.3" })
        }
    }

    func testProgram2026AgesAndPolioProductSequence() {
        let doses = VaccineCatalog().plannedDoses(birthDate: civil(2026, 4, 20), calendar: civilCalendar)
        XCTAssertEqual(doses.filter { $0.entry.id == "dtap" }.map(\.referenceAgeMonths), [2, 4, 6, 18, 72])
        XCTAssertEqual(doses.filter { $0.id.hasPrefix("nip.polio.") }.map(\.entry.id), ["ipv", "ipv", "bopv", "bopv"])
        XCTAssertEqual(doses.filter { $0.entry.id == "mmr" }.map(\.referenceAgeMonths), [8, 18])
        XCTAssertFalse(doses.contains { $0.entry.id == "hpv2" })
        XCTAssertTrue(doses.allSatisfy { $0.entry.funding == .nationalProgram })
    }

    func testProductDependentMilestonesAreInformationOnly() throws {
        let catalog = VaccineCatalog()
        let doses = catalog.plannedDoses(birthDate: civil(2026, 4, 20), excluding: ["start.je", "nip.je.1"],
                                        calendar: civilCalendar)
        let je = try XCTUnwrap(doses.first { $0.entry.id == "je" })
        let hepa = try XCTUnwrap(doses.first { $0.entry.id == "hepa" })
        XCTAssertTrue(je.isStartingAgeOnly)
        XCTAssertEqual(je.referenceAgeMonths, 8)
        XCTAssertEqual(je.referenceDate, civil(2026, 12, 20))
        XCTAssertTrue(hepa.isStartingAgeOnly)
        XCTAssertEqual(hepa.referenceAgeMonths, 18)
        XCTAssertEqual(hepa.referenceDate, civil(2027, 10, 20))
        XCTAssertTrue(catalog.entries.contains { $0.id == "hpv2" })
    }

    func testReferenceDateUsesGregorianMonthEndAndCivilTimeZone() throws {
        // 00:05 in Shanghai is the previous day in UTC, and calendar choice must not alter the schedule.
        let birthday = civil(2028, 1, 31)
        var userCalendar = Calendar(identifier: .islamic)
        userCalendar.timeZone = civilCalendar.timeZone
        let doses = VaccineCatalog().plannedDoses(birthDate: birthday, calendar: userCalendar)
        XCTAssertEqual(try XCTUnwrap(doses.first { $0.id == "nip.hepb.1" }).referenceDate, civil(2028, 1, 31))
        XCTAssertEqual(try XCTUnwrap(doses.first { $0.id == "nip.hepb.2" }).referenceDate, civil(2028, 2, 29))
    }

    func testCatalogDisclosesNationalAndLocalEvidence() throws {
        let national = VaccineCatalog()
        let hangzhou = VaccineCatalog(city: .hangzhou)
        let dongguan = VaccineCatalog(city: .dongguan)
        XCTAssertTrue(national.localSources.isEmpty)
        XCTAssertEqual(hangzhou.localSources.map(\.id), ["hangzhou-clinics"])
        XCTAssertEqual(dongguan.localSources.map(\.id), ["dongguan-clinics", "guangdong-optional"])
        XCTAssertFalse(hangzhou.entries.contains { $0.id == "pentavalent" })
        let fiveInOne = try XCTUnwrap(dongguan.entries.first { $0.id == "pentavalent" })
        XCTAssertEqual(fiveInOne.funding, .usuallySelfPay)
        XCTAssertEqual(fiveInOne.source.id, "guangdong-optional")
        XCTAssertEqual(fiveInOne.alternateSource?.id, "china-nip-2026")
        XCTAssertNotEqual(fiveInOne.name(in: Locale(identifier: "en")), fiveInOne.name)
        for catalog in [national, hangzhou, dongguan] {
            let sourceIDs = Set(catalog.sources.map(\.id))
            XCTAssertEqual(sourceIDs.count, catalog.sources.count)
            XCTAssertEqual(Set(catalog.entries.map(\.id)).count, catalog.entries.count)
            for entry in catalog.entries {
                XCTAssertTrue(sourceIDs.contains(entry.source.id))
                if let alternative = entry.alternateSource {
                    XCTAssertTrue(sourceIDs.contains(alternative.id))
                }
            }
        }
    }

    func testAlternateNotesAreLocalizedForEnglish() throws {
        let en = Locale(identifier: "en")
        let zh = Locale(identifier: "zh_CN")
        for city in VaccineCity.allCases {
            for entry in VaccineCatalog(city: city).entries where entry.alternateNote != nil {
                let zhNote = try XCTUnwrap(entry.alternateNote(in: zh))
                let enNote = try XCTUnwrap(entry.alternateNote(in: en))
                XCTAssertEqual(zhNote, entry.alternateNote)
                XCTAssertNotEqual(enNote, zhNote, "Missing English alternateNote for \(entry.id)")
                let hasCJK = enNote.unicodeScalars.contains { (0x4E00...0x9FFF).contains($0.value) }
                XCTAssertFalse(hasCJK, "English alternateNote for \(entry.id) contains CJK: \(enNote)")
            }
        }
    }
}
