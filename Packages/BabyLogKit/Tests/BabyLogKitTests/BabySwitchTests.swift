import Foundation
import Testing
@testable import BabyLogKit

struct BabySwitchTests {
    private let ada = UUID(uuidString: "AAAAAAAA-AAAA-AAAA-AAAA-AAAAAAAAAAAA")!
    private let bo = UUID(uuidString: "BBBBBBBB-BBBB-BBBB-BBBB-BBBBBBBBBBBB")!

    @Test func tapSelectsByIDAndIgnoresASameName() {
        let known: Set<UUID> = [ada, bo]
        #expect(BabySwitch.decide(stored: ada.uuidString, target: bo, known: known, work: nil) == .select(bo))
        #expect(BabySwitch.decide(stored: "贝贝", target: ada, known: known, work: nil) == .select(ada))
        #expect(BabySwitch.decide(stored: ada.uuidString, target: UUID(), known: known, work: nil) == nil)
    }

    @Test func openWorkOnTheCurrentBabyMustBeConfirmed() {
        let work = BabySwitch.Work(babyID: ada, unsavedForm: true)
        #expect(
            BabySwitch.decide(stored: ada.uuidString, target: bo, known: [ada, bo], work: work)
            == .confirmDiscard(from: ada, to: bo)
        )
        let recording = BabySwitch.Work(babyID: ada, recording: true)
        #expect(
            BabySwitch.decide(stored: ada.uuidString, target: bo, known: [ada, bo], work: recording)
            == .confirmDiscard(from: ada, to: bo)
        )
        let flight = BabySwitch.Work(babyID: ada, aiInFlight: true)
        #expect(
            BabySwitch.decide(stored: ada.uuidString, target: bo, known: [ada, bo], work: flight)
            == .confirmDiscard(from: ada, to: bo)
        )
    }

    @Test func idleOrOtherBabyWorkDoesNotBlock() {
        let idle = BabySwitch.Work(babyID: ada)
        #expect(BabySwitch.decide(stored: ada.uuidString, target: bo, known: [ada, bo], work: idle) == .select(bo))
        let elsewhere = BabySwitch.Work(babyID: bo, unsavedForm: true)
        #expect(BabySwitch.decide(stored: ada.uuidString, target: bo, known: [ada, bo], work: elsewhere) == .select(bo))
        #expect(BabySwitch.decide(stored: ada.uuidString, target: ada, known: [ada, bo], work: idle) == .select(ada))
    }

    @Test func navigationKeepsAnOpenVoiceDraftOnItsOriginalBaby() {
        let source = ada
        let destination = bo
        #expect(!BabySwitch.allowsNavigation(current: source, target: destination, replacesScreen: false,
                                              voicePresented: true, work: nil))
        #expect(BabySwitch.allowsNavigation(current: source, target: source, replacesScreen: false,
                                             voicePresented: true, work: nil))
        #expect(!BabySwitch.allowsNavigation(current: source, target: source, replacesScreen: true,
                                              voicePresented: true, work: nil))
        #expect(BabySwitch.allowsNavigation(current: source, target: destination, replacesScreen: true,
                                             voicePresented: false, work: nil))
    }

    @Test func navigationKeepsUnfinishedFormsAndPendingAssistantWork() {
        let form = BabySwitch.Work(babyID: ada, unsavedForm: true)
        let assistant = BabySwitch.Work(babyID: ada, aiInFlight: true)
        #expect(!BabySwitch.allowsNavigation(current: ada, target: bo, replacesScreen: false,
                                              voicePresented: false, work: form))
        #expect(!BabySwitch.allowsNavigation(current: ada, target: ada, replacesScreen: true,
                                              voicePresented: false, work: assistant))
        #expect(BabySwitch.allowsNavigation(current: ada, target: ada, replacesScreen: false,
                                             voicePresented: false, work: form))
    }

    @Test func pendingDeepLinkCanOnlyBeConsumedByTheIntendedBaby() {
        let link = DeepLink.start(.formula, babyID: bo)
        let route = BabySwitch.RoutedLink(link: link, owner: bo)
        #expect(route.link(for: ada) == nil)
        #expect(route.link(for: nil) == nil)
        #expect(route.link(for: bo) == link)
        let unscoped = BabySwitch.RoutedLink(link: .start(.formula, babyID: nil), owner: ada)
        #expect(unscoped.link(for: bo) == nil)
        #expect(unscoped.link(for: ada) == .start(.formula, babyID: nil))
    }

    @Test func configuredWidgetIgnoresTheAppSelection() {
        let snapshot = WidgetSnapshot(
            selectedBabyID: ada,
            babies: [
                WidgetSnapshot.BabySummary(id: ada, name: "贝贝"),
                WidgetSnapshot.BabySummary(id: bo, name: "贝贝"),
            ]
        )
        #expect(snapshot.baby(id: bo)?.id == bo)
        #expect(snapshot.baby(id: nil)?.id == ada)
        #expect(snapshot.baby(id: UUID())?.id == ada)
    }
}
