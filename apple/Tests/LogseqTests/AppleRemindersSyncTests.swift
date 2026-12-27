#if os(iOS)
import EventKit
import Testing
@testable import Logseq

private final class ReminderStore: EKEventStore {
    var batch: [EKReminder]?
    var lookups = 0

    override func fetchReminders(matching predicate: NSPredicate, completion: @escaping ([EKReminder]?) -> Void) -> Any {
        completion(batch)
        return UUID()
    }

    override func calendarItem(withIdentifier identifier: String) -> EKCalendarItem? {
        lookups += 1
        return nil
    }
}

@MainActor struct AppleRemindersSyncTests {
    private static func resolve(_ parts: DateComponents?) -> Date? {
        guard let parts else { return nil }
        var calendar = Calendar(identifier: .gregorian)
        if let zone = parts.timeZone { calendar.timeZone = zone }
        return calendar.date(from: parts)
    }

    @Test func deadlineConversionPreservesFallbackAndTimedStart() {
        var ny = Calendar(identifier: .gregorian)
        ny.timeZone = TimeZone(identifier: "America/New_York") ?? .gmt
        let fields: Set<Calendar.Component> = [
            .calendar, .timeZone, .year, .month, .day, .hour, .minute, .second
        ]
        let later = AppleRemindersGraph.Deadline(timestamp: 1_793_514_600_000)
        let firstStart = ny.dateComponents(fields, from: Date(timeIntervalSince1970: 1_793_511_000))
        let distinctStart = ny.dateComponents(fields, from: Date(timeIntervalSince1970: 1_793_507_400))
        let exact = AppleRemindersSync.deadlineConversion(later, start: firstStart, calendar: ny, recurring: false)
        #expect(Self.resolve(exact.due) == Date(timeIntervalSince1970: 1_793_514_600))
        #expect(Self.resolve(exact.startOverride) == Date(timeIntervalSince1970: 1_793_511_000))
        #expect(exact.startOverride?.timeZone == .gmt)
        let distinct = AppleRemindersSync.deadlineConversion(later, start: distinctStart, calendar: ny, recurring: false)
        #expect(Self.resolve(distinct.due) == Date(timeIntervalSince1970: 1_793_514_600))
        #expect(Self.resolve(distinct.startOverride) == Date(timeIntervalSince1970: 1_793_507_400))
        #expect(distinct.startOverride?.timeZone == .gmt)
        let floating = DateComponents(year: 2026, month: 11, day: 1, hour: 6, minute: 30, second: 0)
        let restored = AppleRemindersSync.deadlineConversion(later, start: floating, calendar: ny, recurring: false)
        #expect(Self.resolve(restored.due) == Date(timeIntervalSince1970: 1_793_514_600))
        #expect(Self.resolve(restored.startOverride) == Date(timeIntervalSince1970: 1_793_532_600))
        let ordinary = AppleRemindersSync.deadlineConversion(
            .init(timestamp: 1_793_516_400_000), start: firstStart, calendar: ny, recurring: false)
        #expect(ordinary.due == ny.dateComponents(fields, from: Date(timeIntervalSince1970: 1_793_516_400)))
        #expect(ordinary.startOverride == nil)
        let recurring = AppleRemindersSync.deadlineConversion(later, start: firstStart, calendar: ny, recurring: true)
        #expect(recurring.due == ny.dateComponents(fields, from: Date(timeIntervalSince1970: 1_793_514_600)))
        #expect(recurring.startOverride == nil)
        let fractional = AppleRemindersSync.deadlineConversion(
            .init(timestamp: 1_793_514_600_999), start: nil, calendar: ny, recurring: false)
        #expect(Self.resolve(fractional.due) == Date(timeIntervalSince1970: 1_793_514_600))
        #expect(fractional.startOverride == nil)
    }

    @Test func fetchUsesBatchWithoutSynchronousLookups() async throws {
        let store = ReminderStore()
        let list = EKCalendar(for: .reminder, eventStore: store)
        let reminder = EKReminder(eventStore: store)
        reminder.calendar = list
        store.batch = [reminder]
        let items = try await AppleRemindersSync.fetch(list, from: store)
        #expect(items.count == 1)
        #expect(items.first === reminder)
        #expect(store.lookups == 0)
    }

    @Test func fetchDistinguishesEmptyListFromFailedOrMismatchedBatch() async throws {
        let store = ReminderStore()
        let list = EKCalendar(for: .reminder, eventStore: store)
        store.batch = []
        let empty = try await AppleRemindersSync.fetch(list, from: store)
        #expect(empty.isEmpty)
        store.batch = nil
        await #expect(throws: AppleRemindersGraph.Unavailable.self) {
            _ = try await AppleRemindersSync.fetch(list, from: store)
        }
        let other = EKReminder(eventStore: store)
        other.calendar = EKCalendar(for: .reminder, eventStore: store)
        store.batch = [other]
        await #expect(throws: AppleRemindersGraph.Unavailable.self) {
            _ = try await AppleRemindersSync.fetch(list, from: store)
        }
    }
}
#endif
