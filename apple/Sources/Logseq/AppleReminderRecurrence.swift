#if os(iOS)
import EventKit
import Foundation

struct AppleReminderRecurrence: Codable, Equatable {
    private struct Weekday: Codable, Equatable {
        let day: Int
        let week: Int
    }

    private let frequency: Int
    private let interval: Int
    private let calendar: String
    private let firstWeekday: Int
    private let weekdays: [Weekday]?
    private let monthDays: [Int]?
    private let months: [Int]?
    private let yearWeeks: [Int]?
    private let yearDays: [Int]?
    private let positions: [Int]?
    private let endDate: Date?
    private let occurrenceCount: Int?

    init(_ rule: EKRecurrenceRule) {
        frequency = rule.frequency.rawValue
        interval = rule.interval
        calendar = rule.calendarIdentifier
        firstWeekday = rule.firstDayOfTheWeek
        weekdays = rule.daysOfTheWeek?.map { Weekday(day: $0.dayOfTheWeek.rawValue, week: $0.weekNumber) }
        monthDays = rule.daysOfTheMonth?.map(\.intValue)
        months = rule.monthsOfTheYear?.map(\.intValue)
        yearWeeks = rule.weeksOfTheYear?.map(\.intValue)
        yearDays = rule.daysOfTheYear?.map(\.intValue)
        positions = rule.setPositions?.map(\.intValue)
        endDate = rule.recurrenceEnd?.endDate
        occurrenceCount = rule.recurrenceEnd?.occurrenceCount
    }

    func eventKitRule() throws -> EKRecurrenceRule {
        struct UnsupportedRule: Error {}
        guard interval > 0, let frequency = EKRecurrenceFrequency(rawValue: frequency) else { throw UnsupportedRule() }
        let days = try weekdays?.map { value in
            let weekRange = switch frequency {
            case .monthly: -5...5
            case .yearly: -53...53
            default: 0...0
            }
            guard let day = EKWeekday(rawValue: value.day), weekRange.contains(value.week) else { throw UnsupportedRule() }
            return EKRecurrenceDayOfWeek(day, weekNumber: value.week)
        }
        func numbers(_ values: [Int]?, in range: ClosedRange<Int>) throws -> [NSNumber]? {
            try values?.map { value in
                guard value != 0, range.contains(value) else { throw UnsupportedRule() }
                return NSNumber(value: value)
            }
        }
        let end: EKRecurrenceEnd?
        if let endDate { end = EKRecurrenceEnd(end: endDate) }
        else if let occurrenceCount, occurrenceCount > 0 { end = EKRecurrenceEnd(occurrenceCount: occurrenceCount) }
        else { end = nil }
        let rule = EKRecurrenceRule(recurrenceWith: frequency, interval: interval, daysOfTheWeek: days,
            daysOfTheMonth: try numbers(monthDays, in: -31...31), monthsOfTheYear: try numbers(months, in: 1...12),
            weeksOfTheYear: try numbers(yearWeeks, in: -53...53), daysOfTheYear: try numbers(yearDays, in: -366...366),
            setPositions: try numbers(positions, in: -366...366), end: end)
        guard AppleReminderRecurrence(rule) == self else { throw UnsupportedRule() }
        return rule
    }
}
#endif
