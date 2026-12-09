import Foundation
import CryptoKit
import UserNotifications
import LogseqModel

func taskReminderLocalization(for identifier: String) -> String {
    let language = Locale.Language(identifier: identifier.replacingOccurrences(of: "_", with: "-"))
    guard let code = language.languageCode?.identifier else { return "en" }
    if code == "zh" { return language.script?.identifier == "Hant" ? "zh-Hant" : "zh-Hans" }
    return code
}

func taskReminderLocalized(_ key: String) -> String {
    let setting = UserDefaults.standard.string(forKey: "logseq.language") ?? "system"
    let requested = setting == "system" ? Locale.preferredLanguages.first ?? "en" : setting
    let localization = taskReminderLocalization(for: requested)
    if let path = Bundle.module.url(forResource: localization, withExtension: "lproj"),
       let languageBundle = Bundle(url: path) {
        return languageBundle.localizedString(forKey: key, value: key, table: nil)
    }
    return Bundle.module.localizedString(forKey: key, value: key, table: nil)
}

struct NativeTaskReminderProjection: Decodable, Sendable {
    let graphId: String?
    let ready: Bool
    let complete: Bool
    let tasks: [Task]

    struct Task: Decodable, Sendable {
        let uuid: String
        let pageId: String
        let title: String?
        let temporal: Temporal
        let manual: Bool
    }

    enum Temporal: Decodable, Sendable {
        case datetime(Int64)
        case date(Int)

        private enum CodingKeys: String, CodingKey { case kind, timestampMs, day }
        private enum Kind: String, Decodable { case datetime, date }

        init(from decoder: Decoder) throws {
            let values = try decoder.container(keyedBy: CodingKeys.self)
            switch try values.decode(Kind.self, forKey: .kind) {
            case .datetime: self = .datetime(try values.decode(Int64.self, forKey: .timestampMs))
            case .date: self = .date(try values.decode(Int.self, forKey: .day))
            }
        }
    }
}

struct TaskReminderPlan: Sendable, Equatable {
    enum Trigger: Sendable, Equatable {
        case instant
        case localDate(Int)

        static func from(_ components: DateComponents) -> Self? {
            if let zone = components.timeZone {
                return zone.secondsFromGMT() == 0 ? .instant : nil
            }
            guard components.calendar?.identifier == .gregorian,
                  let year = components.year, let month = components.month,
                  let day = components.day,
                  (1_000...9_999).contains(year), (1...12).contains(month),
                  (1...31).contains(day),
                  components.hour == 9, components.minute == 0,
                  components.second == 0,
                  components.isValidDate(in: Calendar(identifier: .gregorian))
            else { return nil }
            return .localDate(year * 10_000 + month * 100 + day)
        }
    }

    struct Item: Sendable, Equatable {
        let identifier: String
        let fireDate: Date
        let graphId: String
        let taskUUID: String
        let pageId: String
        let title: String?
        let manual: Bool
        let trigger: Trigger

        var notificationBody: String {
            if let title, !title.isEmpty { return title }
            return taskReminderLocalized("A task is due.")
        }

        var triggerTimeZone: TimeZone {
            switch trigger {
            case .instant: .gmt
            case .localDate: .autoupdatingCurrent
            }
        }

        var triggerDateComponents: DateComponents {
            var calendar = Calendar(identifier: .gregorian)
            switch trigger {
            case .instant:
                calendar.timeZone = .gmt
                var components = calendar.dateComponents(
                    [.year, .month, .day, .hour, .minute, .second], from: fireDate
                )
                components.calendar = calendar
                components.timeZone = .gmt
                return components
            case .localDate(let day):
                calendar.timeZone = .autoupdatingCurrent
                // Keep the calendar day and 09:00, without pinning the request to
                // the zone that was current when this plan was computed.
                return DateComponents(
                    calendar: calendar,
                    year: day / 10_000, month: (day / 100) % 100, day: day % 100,
                    hour: 9, minute: 0, second: 0
                )
            }
        }
    }
    let items: [Item]
    let eligibleIdentifiers: Set<String>

    static let maximumPendingCount = 64
    static let managedPrefix = "com.logseq.task-reminder."

    static func make(
        from projection: NativeTaskReminderProjection,
        automatic: Bool,
        now: Date = .now,
        timeZone: TimeZone = .current
    ) -> Self {
        guard projection.ready, projection.complete,
              let graphId = projection.graphId, !graphId.isEmpty else {
            return Self(items: [], eligibleIdentifiers: [])
        }

        var calendar = Calendar(identifier: .gregorian)
        calendar.timeZone = timeZone
        let planned = projection.tasks.compactMap { task -> Item? in
            guard automatic || task.manual else { return nil }
            let fireDate: Date
            let trigger: Trigger
            switch task.temporal {
            case .datetime(let timestampMs):
                fireDate = Date(timeIntervalSince1970: Double(timestampMs) / 1_000)
                trigger = .instant
            case .date(let day):
                guard (10_000_000...99_991_231).contains(day) else { return nil }
                let year = day / 10_000
                let month = (day / 100) % 100
                let date = day % 100
                guard let localDay = calendar.date(from: DateComponents(year: year, month: month, day: date))
                else { return nil }
                let checkedDay = calendar.dateComponents([.year, .month, .day], from: localDay)
                guard checkedDay.year == year, checkedDay.month == month, checkedDay.day == date,
                      let nineAM = calendar.date(bySettingHour: 9, minute: 0, second: 0, of: localDay)
                else { return nil }
                fireDate = nineAM
                trigger = .localDate(day)
            }
            // Overdue work is intentionally omitted; adding an already-past UN trigger can
            // create a surprise immediate alert during a graph refresh.
            guard fireDate > now else { return nil }
            return Item(
                identifier: identifier(graphId: graphId, taskUUID: task.uuid),
                fireDate: fireDate,
                graphId: graphId,
                taskUUID: task.uuid,
                pageId: task.pageId,
                title: task.title,
                manual: task.manual,
                trigger: trigger
            )
        }
        return Self(items: planned.sorted {
            if $0.fireDate != $1.fireDate { return $0.fireDate < $1.fireDate }
            return $0.identifier < $1.identifier
        }, eligibleIdentifiers: Set(projection.tasks.compactMap { task in
            (automatic || task.manual) ? identifier(graphId: graphId, taskUUID: task.uuid) : nil
        }))
    }

    fileprivate static func identifier(graphId: String, taskUUID: String) -> String {
        let digest = SHA256.hash(data: Data((graphId + "\u{0}" + taskUUID).utf8))
        return managedPrefix + digest.map { String(format: "%02x", $0) }.joined()
    }
}

struct TaskReminderStoredNotification: Sendable {
    let identifier: String
    let graphId: String?
    let taskUUID: String?
    let pageId: String?
    let body: String
    let manual: Bool?
    let fireDate: Date?
    let trigger: TaskReminderPlan.Trigger?
}

@MainActor final class UserNotificationCenterClient {
    private let center: UNUserNotificationCenter

    init(center: UNUserNotificationCenter = .current()) { self.center = center }

    func authorizationStatus() async -> UNAuthorizationStatus {
        await center.notificationSettings().authorizationStatus
    }

    func requestAuthorization() async throws -> Bool {
        try await center.requestAuthorization(options: [.alert, .sound])
    }

    func pending() async -> [TaskReminderStoredNotification] {
        await center.pendingNotificationRequests().map(Self.record)
    }

    func delivered() async -> [TaskReminderStoredNotification] {
        await center.deliveredNotifications().map { Self.record($0.request) }
    }

    func add(_ item: TaskReminderPlan.Item) async throws {
        let content = UNMutableNotificationContent()
        content.title = taskReminderLocalized("Task reminder")
        content.body = item.notificationBody
        content.userInfo = ["graphId": item.graphId, "taskUUID": item.taskUUID,
                            "pageId": item.pageId, "manual": item.manual]
        content.categoryIdentifier = "LOGSEQ_TASK_REMINDER"
        content.sound = .default
        let request = UNNotificationRequest(
            identifier: item.identifier,
            content: content,
            trigger: UNCalendarNotificationTrigger(dateMatching: item.triggerDateComponents, repeats: false)
        )
        try await center.add(request)
    }

    func removePending(_ identifiers: [String]) async {
        center.removePendingNotificationRequests(withIdentifiers: identifiers)
    }

    func removeDelivered(_ identifiers: [String]) async {
        center.removeDeliveredNotifications(withIdentifiers: identifiers)
    }

    private static func record(_ request: UNNotificationRequest) -> TaskReminderStoredNotification {
        let content = request.content
        let trigger = request.trigger as? UNCalendarNotificationTrigger
        return TaskReminderStoredNotification(
            identifier: request.identifier,
            graphId: content.userInfo["graphId"] as? String,
            taskUUID: content.userInfo["taskUUID"] as? String,
            pageId: content.userInfo["pageId"] as? String,
            body: content.body,
            manual: content.userInfo["manual"] as? Bool,
            fireDate: trigger?.nextTriggerDate(),
            trigger: trigger.flatMap { TaskReminderPlan.Trigger.from($0.dateComponents) }
        )
    }
}


@MainActor
final class TaskReminderCoordinator {
    static let automaticSetting = "logseq.automaticTaskReminders"

    private let center = UserNotificationCenterClient()
    private var tail: Task<Void, Never>?
    private var revision = 0

    var permissionChanged: ((Bool) -> Void)?

    func notificationsBlocked() async -> Bool { await center.authorizationStatus() == .denied }

    func requestPermission() async throws {
        switch await center.authorizationStatus() {
        case .notDetermined:
            let granted = try await center.requestAuthorization()
            permissionChanged?(!granted)
            guard granted else { throw PermissionError.denied }
        case .denied:
            permissionChanged?(true)
            throw PermissionError.denied
        default:
            permissionChanged?(false)
        }
    }

    private enum PermissionError: LocalizedError {
        case denied
        var errorDescription: String? { taskReminderLocalized("Enable Logseq notifications in Settings to set reminders.") }
    }

    @discardableResult
    func refresh(graphID: String, automatic: Bool, coalescing: Bool = true) -> Task<Void, Never> {
        revision += 1
        let requested = coalescing ? revision : nil
        let previous = tail
        let task = Task {
            await previous?.value
            guard isCurrent(requested),
                  let projection = await Self.projection(graphID: graphID),
                  projection.ready && projection.complete,
                  isCurrent(requested) else { return }
            let plan = TaskReminderPlan.make(from: projection, automatic: automatic)
            await reconcile(plan, graphID: graphID, requested: requested)
        }
        tail = task
        return task
    }

    @discardableResult
    func clear(graphID: String? = nil, automaticOnly: Bool = false) -> Task<Void, Never> {
        if graphID == nil { revision += 1 }
        let previous = tail
        let task = Task {
            await previous?.value
            func shouldRemove(_ notification: TaskReminderStoredNotification) -> Bool {
                Self.managed(notification)
                    && (graphID == nil || notification.graphId == graphID)
                    && (!automaticOnly || notification.manual == false)
            }
            let pending = await center.pending().filter(shouldRemove)
            await center.removePending(pending.map(\.identifier))
            let delivered = await center.delivered().filter(shouldRemove)
            await center.removeDelivered(delivered.map(\.identifier))
        }
        tail = task
        return task
    }

    static func projection(graphID: String) async -> NativeTaskReminderProjection? {
        struct Envelope: Decodable {
            let ok: Bool
            let result: NativeTaskReminderProjection?
        }
        let data = try? JSONEncoder().encode(["graphId": graphID])
        guard let data else { return nil }
        let response = await LogseqCore.callAsync(LogseqRPCRequest(
            method: "dispatch", params: LogseqRPCParams(
                action: "taskReminders", payload: String(decoding: data, as: UTF8.self)
            )
        ))
        guard let envelope = try? JSONDecoder().decode(Envelope.self, from: Data(response.utf8)),
              envelope.ok, envelope.result?.graphId == graphID else { return nil }
        return envelope.result
    }

    private nonisolated static func managed(_ notification: TaskReminderStoredNotification) -> Bool {
        notification.identifier.hasPrefix(TaskReminderPlan.managedPrefix)
    }

    private func isCurrent(_ requested: Int?) -> Bool {
        requested == nil || requested == revision
    }

    private func reconcile(_ plan: TaskReminderPlan, graphID: String, requested: Int?) async {
        let pending = await center.pending()
        let delivered = await center.delivered()
        guard isCurrent(requested) else { return }
        let managed = pending.filter { Self.managed($0) && $0.graphId == graphID }
        let scopeDelivered = delivered.filter { Self.managed($0) && $0.graphId == graphID }
        let capacity = max(0, TaskReminderPlan.maximumPendingCount - (pending.count - managed.count))
        let desired = Array(plan.items.prefix(capacity))
        let identifiers = Set(desired.map(\.identifier))
        await center.removePending(managed.filter { !identifiers.contains($0.identifier) }.map(\.identifier))
        // Delivered requests whose task still has a valid reminder may be tapped.
        await center.removeDelivered(scopeDelivered.filter {
            !plan.eligibleIdentifiers.contains($0.identifier)
        }.map(\.identifier))
        let existing = Dictionary(uniqueKeysWithValues: managed.map { ($0.identifier, $0) })
        for item in desired {
            guard isCurrent(requested) else { return }
            if let request = existing[item.identifier],
               request.pageId == item.pageId,
               request.body == item.notificationBody,
               request.manual == item.manual,
               request.fireDate.map({ abs($0.timeIntervalSince(item.fireDate)) < 1 }) == true,
               request.trigger == item.trigger { continue }
            do {
                try await center.add(item)
            } catch {
                logger.error("Could not schedule a task reminder: \(error.localizedDescription)")
            }
        }
    }
}
