import Foundation
import Testing
@testable import BabyLogKit

struct VaccineRecordOptionsTests {
    private let birth = Date(timeIntervalSince1970: 1_780_000_000)
    private func options(_ ids: Set<String> = [], preserving: String? = nil) -> [VaccinePlannedDose] {
        VaccineRecordOptions.doses(cityName: "杭州市", outsideChina: false, birthDate: birth,
                                   recordedIDs: ids, preserving: preserving, today: birth)
    }

    @Test func defaultMovesToNextUnlinkedDoseWithoutSkippingASeries() throws {
        let full = options()
        let first = try #require(full.first)
        let offset = try #require(full.firstIndex { $0.id == "nip.hepb.1" })
        let hepb = full[offset]
        let next = options(Set(full.prefix(offset + 1).map(\.id)))
        #expect(next.first?.id == full.dropFirst(offset + 1).first?.id)
        let nextIDs = Set(next.map(\.id))
        let milestones = full.filter(\.isStartingAgeOnly)
        #expect(nextIDs.contains("nip.hepb.2"))
        #expect(!nextIDs.contains(hepb.id))
        #expect(milestones.isEmpty)
        #expect(options(["custom name"]).first?.id == first.id)
        #expect(options(Set(full.map(\.id))).isEmpty)
        #expect(options(Set(full.map(\.id)), preserving: hepb.id).map(\.id) == [hepb.id])
    }

    @Test func noLocalSuggestionsWithoutSupportedRegionAndUsableBirthday() {
        #expect(VaccineRecordOptions.coverage(cityName: " Dongguan ", outsideChina: false) == .dongguan)
        #expect(VaccineRecordOptions.doses(cityName: "杭州", outsideChina: true, birthDate: birth,
                                           recordedIDs: [], today: birth).isEmpty)
        #expect(VaccineRecordOptions.doses(cityName: "", outsideChina: false, birthDate: nil,
                                           recordedIDs: [], today: birth).isEmpty)
        #expect(VaccineRecordOptions.doses(cityName: "杭州", outsideChina: false,
                                           birthDate: birth.addingTimeInterval(86_400), recordedIDs: [],
                                           today: birth).isEmpty)
    }
}
