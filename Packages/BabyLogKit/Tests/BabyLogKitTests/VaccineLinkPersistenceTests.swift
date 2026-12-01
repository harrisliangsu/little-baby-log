import Foundation
import Testing
@testable import BabyLogKit

@MainActor
struct VaccineLinkPersistenceTests {
    @Test func savedLinkSurvivesOrdinaryEditsAndDoesNotAffectOtherTypes() throws {
        let (_, context) = TestSupport.makeContext()
        let now = Date()
        let baby = Baby.create(name: "Fixture", birthDate: now, in: context)
        let vaccine = LogEvent.create(kind: .vaccine, for: baby, start: now, in: context)
        var draft = EventDraft(kind: .vaccine, now: now)
        draft.activityName = "Fixture vaccine"
        draft.vaccineDoseID = "nip.hepb.1"
        draft.apply(to: vaccine)
        try context.save()
        #expect(vaccine.vaccineDoseID == "nip.hepb.1")
        var edited = EventDraft(event: vaccine)
        edited.notes = "Confirmed at the clinic"
        edited.apply(to: vaccine)
        #expect(vaccine.vaccineDoseID == "nip.hepb.1")
        #expect(vaccine.activityName == "Fixture vaccine")
        let imported = LogEvent.create(kind: .vaccine, for: baby, start: now, in: context)
        var unlinked = EventDraft(kind: .vaccine, now: now)
        unlinked.activityName = "Fixture vaccine"
        unlinked.apply(to: imported)
        #expect(imported.vaccineDoseID == nil)
    }
}
