import Foundation
import Testing
@testable import BabyLogKit

struct RecordReminderDelayTests {
    @Test func relativeDelayCombinesDaysHoursAndMinutes() {
        let now = Date(timeIntervalSince1970: 1_700_000_000)
        let delay = RecordReminderDelay(days: 2, hours: 3, minutes: 4)
        #expect(delay.interval == 183_840)
        #expect(delay.fireDate(after: now) == now.addingTimeInterval(183_840))
    }

    @Test func validatesZeroAndOutOfRangeComponents() {
        #expect(RecordReminderDelay().interval == 60)
        #expect(RecordReminderDelay(minutes: 0).interval == nil)
        #expect(RecordReminderDelay(days: -1).interval == nil)
        #expect(RecordReminderDelay(hours: 24).interval == nil)
        #expect(RecordReminderDelay(minutes: 60).interval == nil)
        #expect(RecordReminderDelay(days: Int.max).interval == nil)
    }
}
