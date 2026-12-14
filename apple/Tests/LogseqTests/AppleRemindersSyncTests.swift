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
