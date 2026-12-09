#if os(iOS)
import Foundation
import LogseqModel

@MainActor struct AppleRemindersGraph {
    struct Configuration: Codable, Equatable {
        let device: String
        let list: String
        let source: String
        let linkList: String
    }

    struct Deadline: Codable, Equatable {
        let timestamp: Int64
        var day: Int?

        init(timestamp: Int64, day: Int? = nil) {
            self.timestamp = timestamp
            self.day = day
        }

        static func == (lhs: Self, rhs: Self) -> Bool {
            if let day = lhs.day { return day == rhs.day }
            return rhs.day == nil && lhs.timestamp == rhs.timestamp
        }

        var calendarDay: Int {
            if let day { return day }
            let date = Date(timeIntervalSince1970: Double(timestamp) / 1_000)
            let parts = Calendar(identifier: .gregorian).dateComponents([.year, .month, .day], from: date)
            return (parts.year ?? 0) * 10_000 + (parts.month ?? 0) * 100 + (parts.day ?? 0)
        }

        var json: [String: Any] { ["timestamp": timestamp, "day": calendarDay, "dateOnly": day != nil] }
    }

    struct Link: Codable, Equatable {
        enum State: String, Codable { case exporting, linked, deleting, removed, detached }

        var state: State
        let list: String
        var identifier: String?
        var externalIdentifier: String?
        var localTitle: String?
        var appleTitle: String?
        var protectedTitle = false
        var localDeadline: Int64?
        var localDeadlineDay: Int?
        var appleDeadline: Deadline?
        var localScheduled: Int64?
        var localScheduledDay: Int?
        var appleScheduled: Int64?
        var localPriority: Priority?
        var applePriority: Int?
        var localCompleted: Bool?
        var appleCompleted: Bool?
        var appleRecurring = false
        var completing = false
        // A present, empty array records a canceled reminder with no repeat rule.
        var suspendedRecurrence: [AppleReminderRecurrence]?
    }

    enum Priority: String, Codable {
        case urgent, high, medium, low

        init?(appleValue: Int) {
            switch appleValue {
            case 1...4: self = .high
            case 5: self = .medium
            case 6...9: self = .low
            default: return nil
            }
        }

        var appleValue: Int {
            switch self {
            case .urgent, .high: 1
            case .medium: 5
            case .low: 9
            }
        }
    }

    struct TaskFields: Decodable, Equatable {
        let rawTitle: String
        let title: String
        let protectedTitle: Bool
        let deadline: Int64?
        let deadlineDay: Int?
        let dateOnly: Bool
        let scheduled: Int64?
        let scheduledDay: Int?
        let scheduledDateOnly: Bool
        let priority: Priority?
        let customPriority: Bool
        let completed: Bool
        let canceled: Bool
        let recurring: Bool
        let editedAt: Int64?

        var due: Deadline? {
            if let deadlineDay {
                let parts = DateComponents(year: deadlineDay / 10_000, month: deadlineDay / 100 % 100, day: deadlineDay % 100)
                guard let date = Calendar(identifier: .gregorian).date(from: parts) else { return nil }
                return Deadline(timestamp: Int64(date.timeIntervalSince1970 * 1_000), day: deadlineDay)
            }
            return deadline.map { Deadline(timestamp: $0) }
        }

        var alarm: Int64? {
            if let scheduledDay {
                let parts = DateComponents(year: scheduledDay / 10_000, month: scheduledDay / 100 % 100,
                                           day: scheduledDay % 100, hour: 9)
                return Calendar(identifier: .gregorian).date(from: parts).map {
                    Int64($0.timeIntervalSince1970 * 1_000)
                }
            }
            return scheduled
        }

        var json: [String: Any] {
            [
                "rawTitle": rawTitle, "title": title, "protectedTitle": protectedTitle,
                "deadline": deadline as Any? ?? NSNull(), "deadlineDay": deadlineDay as Any? ?? NSNull(),
                "dateOnly": dateOnly, "scheduled": scheduled as Any? ?? NSNull(),
                "scheduledDay": scheduledDay as Any? ?? NSNull(), "scheduledDateOnly": scheduledDateOnly,
                "priority": priority?.rawValue as Any? ?? NSNull(), "customPriority": customPriority,
                "completed": completed, "canceled": canceled, "recurring": recurring,
                "editedAt": editedAt as Any? ?? NSNull(),
            ]
        }
    }

    struct Entry: Decodable {
        let uuid: String
        let link: String?
        let task: TaskFields?
        let deleted: Bool
        let confirmedLink: String?

        var association: Link? { AppleRemindersGraph.decode(Link.self, link) }
    }

    struct Snapshot: Decodable {
        let graphId: String
        let configuration: String?
        let projectedConfiguration: String?
        let deadlineDateOnly: Bool
        let scheduledDateOnly: Bool
        let links: [Entry]

        var binding: Configuration? { AppleRemindersGraph.decode(Configuration.self, configuration) }
    }

    struct Unavailable: Error {}

    let device: String
    let graphID: String
    let applyResponse: (String) throws -> Void

    func snapshot(task: String? = nil, includeDisconnected: Bool = false) async throws -> Snapshot {
        var fields: [String: Any] = [:]
        if let task { fields["uuid"] = task }
        if includeDisconnected { fields["includeDisconnected"] = true }
        struct Reply: Decodable { let result: Snapshot }
        let data = try await call("appleRemindersSnapshot", fields)
        return try JSONDecoder().decode(Reply.self, from: data).result
    }

    func configure(snapshot: Snapshot, binding: Configuration?) async throws {
        let encoded = try binding.map(Self.encode)
        _ = try await call("configureAppleReminders", [
            "expected": snapshot.configuration as Any? ?? NSNull(),
            "configuration": encoded as Any? ?? NSNull(),
        ])
    }

    func change(
        _ uuid: String, snapshot: Snapshot, entry: Entry?, to link: Link,
        changes: [String: Any] = [:], importTitle: String? = nil
    ) async throws {
        guard let configuration = snapshot.configuration else { throw Unavailable() }
        var fields: [String: Any] = [
            "uuid": uuid, "configuration": configuration,
            "expectedLink": entry?.link as Any? ?? NSNull(),
            "expectedTask": entry?.task?.json as Any? ?? NSNull(),
            "link": try Self.encode(link), "changes": changes,
        ]
        if let importTitle { fields["importTitle"] = importTitle }
        _ = try await call("changeAppleReminder", fields)
    }

    private func call(_ action: String, _ fields: [String: Any]) async throws -> Data {
        var fields = fields
        fields["graphId"] = graphID
        fields["device"] = device
        let payload = try JSONSerialization.data(withJSONObject: fields)
        let response = await LogseqCore.callAsync(LogseqRPCRequest(method: "dispatch",
            params: LogseqRPCParams(action: action, payload: String(decoding: payload, as: UTF8.self))))
        let data = Data(response.utf8)
        struct Reply: Decodable { let ok: Bool }
        guard try JSONDecoder().decode(Reply.self, from: data).ok else { throw Unavailable() }
        if action != "appleRemindersSnapshot" { try applyResponse(response) }
        return data
    }

    private static func encode(_ value: some Encodable) throws -> String {
        let encoder = JSONEncoder()
        encoder.outputFormatting = .sortedKeys
        return String(decoding: try encoder.encode(value), as: UTF8.self)
    }

    private nonisolated static func decode<T: Decodable>(_ type: T.Type, _ value: String?) -> T? {
        guard let value else { return nil }
        return try? JSONDecoder().decode(type, from: Data(value.utf8))
    }
}
#endif
