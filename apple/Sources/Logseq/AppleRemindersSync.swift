#if os(iOS)
import CryptoKit
@preconcurrency import EventKit
import Foundation
import Observation
import OSLog

@available(iOS 17.0, *)
@MainActor @Observable final class AppleRemindersSync {
    typealias Graph = AppleRemindersGraph
    typealias Link = Graph.Link

    enum Status: Equatable {
        case off, waiting, otherDevice, active
        case paused(PauseReason)
    }

    enum PauseReason: Equatable {
        case access, list, reconcile
    }

    private let store = EKEventStore()
    private let logger = Logger(subsystem: "com.logseq.logseq", category: "apple-reminders")
    private let device: String
    private var scope: Graph?
    private var work: Task<Void, Never>?
    private var queued = false
    private var missing: Set<String> = []
    private(set) var status = Status.off
    private(set) var linkRevision = 0
    private(set) var listName: String?
    private(set) var conflictedTasks: Set<String> = []

    func taskLink(_ task: String) async throws -> Link? {
        guard let scope else { throw Graph.Unavailable() }
        return try await scope.snapshot(task: task).links.first(where: { $0.uuid == task })?.association
    }

    init(defaults: UserDefaults = .standard) {
        let key = "logseq.appleRemindersDevice"
        let device = defaults.string(forKey: key) ?? UUID().uuidString
        self.device = device
        defaults.set(device, forKey: key)
    }

    func useGraph(_ graphID: String?, applyResponse: @escaping (String) throws -> Void) {
        if scope?.graphID != graphID {
            scope = graphID.map { Graph(device: device, graphID: $0, applyResponse: applyResponse) }
            missing = []
            conflictedTasks = []
            listName = nil
            status = .off
            linkRevision += 1
        }
        refresh()
    }

    func refresh() {
        queued = true
        guard work == nil, scope != nil else { return }
        work = Task {
            repeat {
                queued = false
                if let scope {
                    do { try await reconcile(scope) }
                    catch {
                        if self.scope?.graphID == scope.graphID {
                            status = .paused(.reconcile)
                            logger.error("Apple Reminders reconciliation paused: \(error.localizedDescription)")
                        }
                    }
                }
            } while queued && scope != nil
            work = nil
        }
    }

    func writableLists() async throws -> [EKCalendar] {
        guard try await store.requestFullAccessToReminders() else { throw Graph.Unavailable() }
        return store.calendars(for: .reminder).filter(\.allowsContentModifications)
    }

    func connect(list: EKCalendar, replacingUnavailableList: Bool = false) async throws {
        guard let scope, EKEventStore.authorizationStatus(for: .reminder) == .fullAccess,
              list.allowsContentModifications else { throw Graph.Unavailable() }
        let snapshot = try await scope.snapshot(includeDisconnected: true)
        guard self.scope?.graphID == scope.graphID,
              snapshot.configuration == snapshot.projectedConfiguration else { throw Graph.Unavailable() }
        if let binding = snapshot.binding {
            guard replacingUnavailableList, binding.device == device,
                  writableList(for: binding) == nil else { throw Graph.Unavailable() }
        } else if replacingUnavailableList {
            throw Graph.Unavailable()
        }
        let links = snapshot.links.compactMap(\.association).filter {
            $0.state == .linked || $0.state == .deleting || $0.state == .exporting
        }
        if !links.isEmpty {
            let items = try await Self.fetch(list, from: store)
            for link in links where link.state != .exporting {
                let matches = items.filter { item in
                    (link.identifier != nil && item.calendarItemIdentifier == link.identifier)
                        || (link.externalIdentifier != nil && item.calendarItemExternalIdentifier == link.externalIdentifier)
                }
                guard matches.count == 1 || (matches.isEmpty && link.list == list.calendarIdentifier) else {
                    throw Graph.Unavailable()
                }
            }
        }
        let linkLists = Set(links.map(\.list))
        guard linkLists.count <= 1, self.scope?.graphID == scope.graphID else { throw Graph.Unavailable() }
        try await scope.configure(snapshot: snapshot, binding: .init(
            device: device, list: list.calendarIdentifier, source: list.source.sourceIdentifier,
            linkList: linkLists.first ?? list.calendarIdentifier
        ))
        refresh()
    }

    func disconnect() async throws {
        await work?.value
        guard let scope else { throw Graph.Unavailable() }
        let snapshot = try await scope.snapshot()
        guard snapshot.binding?.device == device, self.scope?.graphID == scope.graphID else {
            throw Graph.Unavailable()
        }
        try await scope.configure(snapshot: snapshot, binding: nil)
        refresh()
    }

    func setLinked(task: String, linked: Bool) async throws {
        await work?.value
        guard let scope else { throw Graph.Unavailable() }
        let snapshot = try await scope.snapshot(task: task)
        guard self.scope?.graphID == scope.graphID, let binding = snapshot.binding, binding.device == device,
              let entry = snapshot.links.first(where: { $0.uuid == task }), entry.task != nil else {
            throw Graph.Unavailable()
        }
        if linked {
            let next: Link
            switch entry.association?.state {
            case .detached:
                guard var link = entry.association, link.list == binding.linkList else { throw Graph.Unavailable() }
                link.state = link.identifier == nil ? .exporting : .linked
                next = link
            case .removed, nil:
                next = Link(state: .exporting, list: binding.linkList)
            default: return
            }
            try await scope.change(task, snapshot: snapshot, entry: entry, to: next)
        } else if var link = entry.association {
            link.state = .detached
            try await scope.change(task, snapshot: snapshot, entry: entry, to: link)
        }
        linkRevision += 1
        refresh()
    }

    private func writableList(for binding: Graph.Configuration) -> EKCalendar? {
        guard let list = store.calendar(withIdentifier: binding.list),
              list.source.sourceIdentifier == binding.source, list.allowsContentModifications else { return nil }
        return list
    }

    private func reconcile(_ graph: Graph) async throws {
        let snapshot = try await graph.snapshot()
        guard scope?.graphID == graph.graphID else { return }
        guard snapshot.configuration == snapshot.projectedConfiguration else {
            status = .waiting
            return
        }
        guard let binding = snapshot.binding else {
            status = .off
            listName = nil
            return
        }
        guard binding.device == device else {
            status = .otherDevice
            return
        }
        guard EKEventStore.authorizationStatus(for: .reminder) == .fullAccess else {
            status = .paused(.access)
            return
        }
        guard let list = writableList(for: binding) else {
            listName = nil
            status = .paused(.list)
            return
        }
        let items = try await Self.fetch(list, from: store)
        guard scope?.graphID == graph.graphID else { return }
        listName = list.title
        status = .active
        var conflicts = Set<String>()
        var claimed = Set<String>()
        var unresolved = false
        let byID = Dictionary(grouping: items, by: \.calendarItemIdentifier)
        let byExternalID = Dictionary(grouping: items, by: \.calendarItemExternalIdentifier)
        let byURL = Dictionary(grouping: items, by: \.url)
        for entry in snapshot.links {
            guard let link = entry.association else { continue }
            if link.list != binding.linkList {
                if link.state == .linked || link.state == .deleting || link.state == .exporting { unresolved = true }
                continue
            }
            let marker = Self.marker(graph: graph.graphID, task: entry.uuid)
            let local = link.identifier.flatMap { byID[$0] } ?? []
            let external = link.externalIdentifier.flatMap { byExternalID[$0] } ?? []
            let markerItems = byURL[marker] ?? []
            // A repeated item can leave completed occurrences with the same marker.
            let marked = link.appleRecurring && (link.suspendedRecurrence == nil || !local.isEmpty || !external.isEmpty)
                ? markerItems.filter { !$0.isCompleted } : markerItems
            let matches = Dictionary(grouping: local + external + marked, by: \.calendarItemIdentifier)
                .values.compactMap(\.first)
            for item in matches { claimed.insert(item.calendarItemIdentifier) }
            guard entry.confirmedLink == entry.link, matches.count <= 1 else {
                if matches.count > 1 { unresolved = true }
                continue
            }
            guard link.state != .removed && link.state != .detached else { continue }
            if let item = matches.first, let task = entry.task,
               !task.canceled && task.recurring && item.hasRecurrenceRules {
                conflicts.insert(entry.uuid)
            }
            if try await update(graph, snapshot: snapshot, entry: entry, link: link, item: matches.first, list: list) {
                conflictedTasks = conflicts
                linkRevision += 1
                return
            }
            if matches.isEmpty { unresolved = true }
        }
        conflictedTasks = conflicts
        // A link with unknown identity may still correspond to an unclaimed item.
        if unresolved { status = .paused(.reconcile); return }
        let existing = Set(snapshot.links.map(\.uuid))
        for item in items where !item.isCompleted && !claimed.contains(item.calendarItemIdentifier) {
            guard item.url?.scheme != "logseq" || item.url?.host != "apple-reminders" else { continue }
            let uuid = Self.uuid(for: "\(graph.graphID)\0\(binding.list)\0\(item.calendarItemIdentifier)")
            guard !existing.contains(uuid), let title = item.title, !title.isEmpty else { continue }
            let due = Self.deadline(item)
            let alarm = Self.scheduledAlarm(item)?.timestamp
            let scheduled = alarm.map { Graph.Deadline(timestamp: $0) }
            let priority = Graph.Priority(appleValue: item.priority)
            let link = Link(
                state: .linked, list: binding.linkList, identifier: item.calendarItemIdentifier,
                externalIdentifier: item.calendarItemExternalIdentifier,
                appleTitle: Self.titleFingerprint(title),
                localDeadline: snapshot.deadlineDateOnly ? nil : due?.timestamp,
                localDeadlineDay: snapshot.deadlineDateOnly ? due?.calendarDay : due?.day,
                appleDeadline: due, localScheduled: snapshot.scheduledDateOnly ? nil : alarm,
                localScheduledDay: snapshot.scheduledDateOnly ? scheduled?.calendarDay : nil, appleScheduled: alarm,
                localPriority: priority, applePriority: priority?.appleValue ?? 0,
                localCompleted: false, appleCompleted: false, appleRecurring: item.hasRecurrenceRules
            )
            var changes: [String: Any] = ["completed": false]
            if let due { changes["deadline"] = due.json }
            if let scheduled { changes["scheduled"] = scheduled.json }
            if let priority { changes["priority"] = priority.rawValue }
            try await graph.change(uuid, snapshot: snapshot, entry: nil, to: link, changes: changes, importTitle: title)
        }
    }

    private func update(
        _ graph: Graph, snapshot: Graph.Snapshot, entry: Graph.Entry,
        link original: Link, item: EKReminder?, list: EKCalendar
    ) async throws -> Bool {
        var link = original
        let uuid = entry.uuid
        let marker = Self.marker(graph: graph.graphID, task: uuid)
        if item != nil { missing.remove(uuid) }
        if entry.deleted {
            if link.state != .deleting {
                link.state = .deleting
            } else if let item {
                let latest = try await verifiedEntry(graph, snapshot: snapshot, entry: entry)
                guard latest.deleted else { return false }
                try store.remove(item, commit: true)
                link.state = .removed
            } else if confirmedMissing(link, entry: uuid, list: list) {
                link.state = .removed
            }
        } else if let task = entry.task {
            if link.state == .deleting {
                link.state = .linked
            } else if let item, task.canceled || link.suspendedRecurrence != nil {
                if link.state == .exporting { link = Self.baseline(link, task: task, item: item) }
                try await syncCancellation(graph, snapshot: snapshot, entry: entry, link: &link, item: item, canceled: task.canceled)
            } else if let item {
                let edits = try await merge(graph, snapshot: snapshot, entry: entry, task: task, link: &link, item: item)
                if link != original || !edits.isEmpty {
                    try await graph.change(uuid, snapshot: snapshot, entry: entry, to: link, changes: edits)
                    return true
                }
            } else if link.state == .exporting {
                guard !task.canceled else { return false }
                _ = try await verifiedEntry(graph, snapshot: snapshot, entry: entry)
                let created = EKReminder(eventStore: store)
                created.calendar = list
                created.title = task.title
                created.url = marker
                Self.setDeadline(task.due, for: created)
                Self.setAlarm(task.alarm, replacing: nil, in: created)
                created.priority = task.priority?.appleValue ?? 0
                created.isCompleted = task.completed
                try store.save(created, commit: true)
                // Keep the marker in EventKit so a retry can adopt this item.
                link = Self.baseline(link, task: task, item: created)
            } else if confirmedMissing(link, entry: uuid, list: list) {
                link.state = .removed
            }
        }
        guard link != original else { return false }
        try await graph.change(uuid, snapshot: snapshot, entry: entry, to: link)
        return true
    }

    private func syncCancellation(
        _ graph: Graph, snapshot: Graph.Snapshot, entry: Graph.Entry,
        link: inout Link, item: EKReminder, canceled: Bool
    ) async throws {
        let rules = (item.recurrenceRules ?? []).map(AppleReminderRecurrence.init)
        if canceled, link.suspendedRecurrence == nil || (!rules.isEmpty && rules != link.suspendedRecurrence) {
            // Persist a verified restoration of the rule before removing it from EventKit.
            for rule in rules { _ = try rule.eventKitRule() }
            link.suspendedRecurrence = rules
            link.completing = false
            return
        }
        let desiredRules = canceled ? [] : link.suspendedRecurrence ?? []
        if item.isCompleted != canceled || rules != desiredRules {
            let id = item.calendarItemIdentifier
            let calendar = item.calendar.calendarIdentifier
            let modified = item.lastModifiedDate
            _ = try await verifiedEntry(graph, snapshot: snapshot, entry: entry)
            guard let current = store.calendarItem(withIdentifier: id) as? EKReminder,
                  current.calendar.calendarIdentifier == calendar, current.lastModifiedDate == modified,
                  (current.recurrenceRules ?? []).map(AppleReminderRecurrence.init) == rules
            else { throw Graph.Unavailable() }
            if !canceled, current.isCompleted { current.isCompleted = false }
            if rules != desiredRules {
                current.recurrenceRules = desiredRules.isEmpty ? nil : try desiredRules.map { try $0.eventKitRule() }
            }
            if canceled, !current.isCompleted { current.isCompleted = true }
            try store.save(current, commit: true)
        }
        link.identifier = item.calendarItemIdentifier
        link.externalIdentifier = item.calendarItemExternalIdentifier
        link.suspendedRecurrence = canceled ? link.suspendedRecurrence ?? [] : nil
        link.appleRecurring = canceled ? link.suspendedRecurrence?.isEmpty == false : !desiredRules.isEmpty
        link.completing = false
        link.appleCompleted = canceled
        // On reopening, the normal merge can handle a subsequent Done action.
        link.localCompleted = false
    }

    private func merge(
        _ graph: Graph, snapshot: Graph.Snapshot, entry: Graph.Entry,
        task: Graph.TaskFields, link: inout Link, item: EKReminder
    ) async throws -> [String: Any] {
        if link.state == .exporting {
            link = Self.baseline(link, task: task, item: item)
            return [:]
        }
        let modifiedAt = item.lastModifiedDate
        let appleTime = modifiedAt.map { Int64($0.timeIntervalSince1970 * 1_000) }
        let appleTitle = item.title ?? ""
        let appleDue = Self.deadline(item)
        let appleDone = item.isCompleted
        let alarm = Self.scheduledAlarm(item)
        let appleAlarm = alarm?.timestamp
        let rawApplePriority = item.priority
        let applePriority = Graph.Priority(appleValue: rawApplePriority)?.appleValue ?? 0
        let newSyncFields = link.applePriority == nil
        func winner(local: Bool, apple: Bool) -> Side? {
            switch (local, apple) {
            case (true, false): .logseq
            case (false, true): .apple
            case (false, false): nil
            case (true, true):
                if let localTime = task.editedAt, let appleTime {
                    localTime >= appleTime ? .logseq : .apple
                } else { nil }
            }
        }
        var changes: [String: Any] = [:]
        var titleToSave: String?
        var dueToSave: Graph.Deadline??
        var doneToSave: Bool?
        var alarmToSave: Int64??
        var priorityToSave: Int?
        let localTitle = Self.titleFingerprint(task.rawTitle)
        let localTitleChanged = link.localTitle != nil && link.localTitle != localTitle
        let appleTitleFingerprint = Self.titleFingerprint(appleTitle)
        let appleTitleChanged = link.appleTitle != appleTitleFingerprint
        if task.protectedTitle || link.protectedTitle {
            if localTitleChanged || link.protectedTitle != task.protectedTitle {
                titleToSave = task.title
            }
            link.localTitle = localTitle
            link.appleTitle = titleToSave.map(Self.titleFingerprint) ?? appleTitleFingerprint
            link.protectedTitle = task.protectedTitle
        } else if task.title == appleTitle {
            link.localTitle = localTitle
            link.appleTitle = appleTitleFingerprint
        } else {
            switch winner(local: localTitleChanged, apple: appleTitleChanged) {
            case .logseq:
                titleToSave = task.title
                link.localTitle = localTitle
                link.appleTitle = Self.titleFingerprint(task.title)
            case .apple:
                changes["title"] = appleTitle
                link.localTitle = nil // Adopt the stored form after the shared title transaction.
                link.appleTitle = appleTitleFingerprint
            case nil: break
            }
        }

        let localDeadlineChanged = link.localDeadline != task.deadline || link.localDeadlineDay != task.deadlineDay
        let localAlarmChanged = link.localScheduled != task.scheduled || link.localScheduledDay != task.scheduledDay
        let localDateChanged = localDeadlineChanged || localAlarmChanged
        let localDoneChanged = link.localCompleted != task.completed
        let appleDoneChanged = link.appleCompleted != appleDone
        let appleDateChanged = link.appleDeadline != appleDue
        let appleAlarmChanged = alarm != nil && link.appleScheduled != appleAlarm
        let appleOccurrenceChanged = appleDateChanged || (!newSyncFields && appleAlarmChanged)
        let recurrenceConflict = task.recurring && item.hasRecurrenceRules
        var syncAlarm = !recurrenceConflict
        var alarmWinner: Side?
        func importDeadline() {
            changes["deadline"] = appleDue.map(\.json) as Any? ?? NSNull()
            link.localDeadline = task.dateOnly ? nil : appleDue?.timestamp
            link.localDeadlineDay = task.dateOnly ? appleDue?.calendarDay : appleDue?.day
            link.appleDeadline = appleDue
        }
        if !recurrenceConflict {
            if link.completing || (link.appleRecurring && task.completed && appleOccurrenceChanged) {
                if !appleOccurrenceChanged && !appleDone && item.hasRecurrenceRules {
                    // EventKit advances the retained active item when this occurrence is completed.
                    doneToSave = true
                    syncAlarm = false
                } else {
                    importDeadline()
                    alarmWinner = .apple
                    if task.completed != appleDone { changes["completed"] = appleDone }
                    link.localCompleted = appleDone
                    link.appleCompleted = appleDone
                    link.completing = false
                }
            } else if task.recurring && appleDone && (appleDoneChanged || localDateChanged) {
                if !localDateChanged {
                    changes["completed"] = true
                    syncAlarm = false
                } else {
                    dueToSave = .some(task.due)
                    doneToSave = false
                    if localAlarmChanged { alarmWinner = .logseq }
                    link.localDeadline = task.deadline
                    link.localDeadlineDay = task.deadlineDay
                    link.appleDeadline = dueToSave ?? nil
                    link.appleCompleted = false
                    link.localCompleted = false
                }
            } else {
                if let side = winner(local: localDeadlineChanged, apple: appleDateChanged) {
                    switch side {
                    case .logseq:
                        let due = task.due
                        dueToSave = .some(due)
                        link.appleDeadline = due
                        link.localDeadline = task.deadline
                        link.localDeadlineDay = task.deadlineDay
                    case .apple:
                        importDeadline()
                    }
                }
                if task.completed == appleDone {
                    link.localCompleted = task.completed
                    link.appleCompleted = appleDone
                } else if let side = winner(local: localDoneChanged, apple: appleDoneChanged) {
                    switch side {
                    case .logseq where item.hasRecurrenceRules && task.completed:
                        // Commit the occurrence being completed before writing to EventKit.
                        link.completing = true
                    case .logseq:
                        doneToSave = task.completed
                        link.localCompleted = task.completed
                        link.appleCompleted = task.completed
                    case .apple:
                        changes["completed"] = appleDone
                        link.localCompleted = appleDone
                        link.appleCompleted = appleDone
                    }
                }
            }
        }
        // Scheduled owns this alert. A Logseq occurrence advance can move Scheduled;
        // an edit to Deadline alone leaves the independent alert in place.
        if syncAlarm, !link.completing, alarm != nil {
            let localAlarm = task.alarm
            if localAlarm == appleAlarm {
                link.localScheduled = task.scheduled
                link.localScheduledDay = task.scheduledDay
                link.appleScheduled = appleAlarm
            } else {
                let side = alarmWinner ?? (newSyncFields ? (localAlarm == nil ? .apple : .logseq)
                    : winner(local: localAlarmChanged, apple: appleAlarmChanged))
                switch side {
                case .logseq:
                    alarmToSave = .some(localAlarm)
                    link.localScheduled = task.scheduled
                    link.localScheduledDay = task.scheduledDay
                    link.appleScheduled = localAlarm
                case .apple:
                    let value = appleAlarm.map { Graph.Deadline(timestamp: $0) }
                    changes["scheduled"] = value.map(\.json) as Any? ?? NSNull()
                    link.localScheduled = task.scheduledDateOnly ? nil : appleAlarm
                    link.localScheduledDay = task.scheduledDateOnly ? value?.calendarDay : nil
                    link.appleScheduled = appleAlarm
                case nil: break
                }
            }
        }

        let localPriority = task.priority?.appleValue ?? 0
        if task.customPriority || localPriority == applePriority {
            link.localPriority = task.priority
            link.applePriority = applePriority
        } else {
            let side = newSyncFields ? (task.priority == nil ? Side.apple : .logseq)
                : winner(local: link.localPriority != task.priority, apple: link.applePriority != applePriority)
            switch side {
            case .logseq:
                priorityToSave = localPriority
                link.localPriority = task.priority
                link.applePriority = localPriority
            case .apple:
                let priority = Graph.Priority(appleValue: applePriority)
                changes["priority"] = priority?.rawValue as Any? ?? NSNull()
                link.localPriority = priority
                link.applePriority = applePriority
            case nil: break
            }
        }
        link.identifier = item.calendarItemIdentifier
        link.externalIdentifier = item.calendarItemExternalIdentifier
        link.appleRecurring = item.hasRecurrenceRules

        if titleToSave != nil || dueToSave != nil || doneToSave != nil || alarmToSave != nil || priorityToSave != nil {
            _ = try await verifiedEntry(graph, snapshot: snapshot, entry: entry)
            guard let current = store.calendarItem(withIdentifier: item.calendarItemIdentifier) as? EKReminder,
                  current.calendar.calendarIdentifier == item.calendar.calendarIdentifier,
                  current.isCompleted == appleDone, current.title == appleTitle,
                  Self.deadline(current) == appleDue, current.priority == rawApplePriority,
                  Self.scheduledAlarm(current)?.timestamp == appleAlarm,
                  current.lastModifiedDate == modifiedAt
            else { throw Graph.Unavailable() }
            if let titleToSave { current.title = titleToSave }
            if let alarmToSave { Self.setAlarm(alarmToSave, replacing: Self.scheduledAlarm(current)?.alarm, in: current) }
            if let dueToSave { Self.setDeadline(dueToSave, for: current) }
            if let doneToSave { current.isCompleted = doneToSave }
            if let priorityToSave { current.priority = priorityToSave }
            try store.save(current, commit: true)
            if alarmToSave != nil { link.appleScheduled = Self.scheduledAlarm(current)?.timestamp }
            if !link.completing {
                link.appleDeadline = Self.deadline(current)
                link.appleCompleted = current.isCompleted
            }
        }
        return changes
    }

    private enum Side { case logseq, apple }

    private static func baseline(_ previous: Link, task: Graph.TaskFields, item: EKReminder) -> Link {
        var link = previous
        link.state = .linked
        link.identifier = item.calendarItemIdentifier
        link.externalIdentifier = item.calendarItemExternalIdentifier
        link.localTitle = titleFingerprint(task.rawTitle)
        link.appleTitle = item.title.map(titleFingerprint)
        link.protectedTitle = task.protectedTitle
        link.localDeadline = task.deadline
        link.localDeadlineDay = task.deadlineDay
        link.appleDeadline = deadline(item)
        link.localScheduled = task.scheduled
        link.localScheduledDay = task.scheduledDay
        link.appleScheduled = scheduledAlarm(item)?.timestamp
        link.localPriority = task.priority
        link.applePriority = Graph.Priority(appleValue: item.priority)?.appleValue ?? 0
        link.localCompleted = task.completed
        link.appleCompleted = item.isCompleted
        link.appleRecurring = item.hasRecurrenceRules
        return link
    }

    private struct ScheduledAlarm {
        let alarm: EKAlarm?
        let timestamp: Int64?
    }

    private static func scheduledAlarm(_ item: EKReminder) -> ScheduledAlarm? {
        let alarms = (item.alarms ?? []).filter { $0.structuredLocation == nil && $0.proximity == .none }
        guard alarms.count <= 1 else { return nil }
        guard let alarm = alarms.first else { return ScheduledAlarm(alarm: nil, timestamp: nil) }
        let date = alarm.absoluteDate ?? (item.startDateComponents.flatMap(\.date)
            ?? deadline(item).map { Date(timeIntervalSince1970: Double($0.timestamp) / 1_000) })?
            .addingTimeInterval(alarm.relativeOffset)
        guard let date else { return nil }
        let timestamp = (date.timeIntervalSince1970 * 1_000).rounded()
        guard (-62_135_596_800_000...253_402_300_799_999).contains(timestamp) else { return nil }
        return ScheduledAlarm(alarm: alarm, timestamp: Int64(timestamp))
    }

    private static func setAlarm(_ timestamp: Int64?, replacing alarm: EKAlarm?, in item: EKReminder) {
        if let alarm { item.removeAlarm(alarm) }
        if let timestamp { item.addAlarm(EKAlarm(absoluteDate: Date(timeIntervalSince1970: Double(timestamp) / 1_000))) }
    }

    private static func deadline(_ item: EKReminder) -> Graph.Deadline? {
        guard let parts = item.dueDateComponents, let year = parts.year,
              let month = parts.month, let day = parts.day else { return nil }
        var calendar = Calendar(identifier: .gregorian)
        if let zone = parts.timeZone { calendar.timeZone = zone }
        guard let date = calendar.date(from: parts) else { return nil }
        return .init(timestamp: Int64(date.timeIntervalSince1970 * 1_000),
            day: parts.hour == nil ? year * 10_000 + month * 100 + day : nil)
    }

    static func deadlineConversion(
        _ deadline: Graph.Deadline, start: DateComponents?, calendar: Calendar, recurring: Bool
    ) -> (due: DateComponents, startOverride: DateComponents?) {
        if let day = deadline.day {
            return (DateComponents(calendar: calendar,
                year: day / 10_000, month: day / 100 % 100, day: day % 100), nil)
        }
        let fields: Set<Calendar.Component> = [
            .calendar, .timeZone, .year, .month, .day, .hour, .minute, .second
        ]
        let date = Date(timeIntervalSince1970: Double(deadline.timestamp) / 1_000)
        let parts = calendar.dateComponents(fields, from: date)
        if recurring || calendar.date(from: parts)?.timeIntervalSince1970 == date.timeIntervalSince1970.rounded(.down) {
            return (parts, nil)
        }
        func utc(_ instant: Date) -> DateComponents {
            var utc = Calendar(identifier: .gregorian)
            utc.timeZone = .gmt
            return utc.dateComponents(fields, from: instant)
        }
        // EventKit saves an updated due using the start timezone, so emit GMT
        // for due and for any existing timed start at its current instant.
        var startOverride: DateComponents?
        if let start, start.hour != nil {
            var source = Calendar(identifier: .gregorian)
            source.timeZone = start.timeZone ?? calendar.timeZone
            if let instant = source.date(from: start) {
                startOverride = utc(instant)
            }
        }
        return (utc(date), startOverride)
    }

    private static func setDeadline(_ deadline: Graph.Deadline?, for item: EKReminder) {
        guard let deadline else { item.dueDateComponents = nil; return }
        let calendar = Calendar(identifier: .gregorian)
        let conversion = deadlineConversion(deadline, start: item.startDateComponents,
            calendar: calendar, recurring: item.hasRecurrenceRules)
        if let start = conversion.startOverride { item.startDateComponents = start }
        item.dueDateComponents = conversion.due
        if item.startDateComponents == nil { item.startDateComponents = item.dueDateComponents }
    }

    private func verifiedEntry(_ graph: Graph, snapshot: Graph.Snapshot, entry: Graph.Entry) async throws -> Graph.Entry {
        let current = try await graph.snapshot(task: entry.uuid)
        guard scope?.graphID == graph.graphID, current.configuration == snapshot.configuration,
              current.projectedConfiguration == snapshot.configuration,
              EKEventStore.authorizationStatus(for: .reminder) == .fullAccess,
              let latest = current.links.first(where: { $0.uuid == entry.uuid }),
              latest.confirmedLink == entry.confirmedLink, latest.link == entry.link,
              latest.task == entry.task
        else { throw Graph.Unavailable() }
        return latest
    }

    private func confirmedMissing(_ link: Link, entry: String, list: EKCalendar) -> Bool {
        if let identifier = link.identifier, store.calendarItem(withIdentifier: identifier) != nil { return false }
        if let external = link.externalIdentifier,
           !store.calendarItems(withExternalIdentifier: external).isEmpty { return false }
        guard link.identifier != nil, store.calendar(withIdentifier: list.calendarIdentifier) != nil else { return false }
        // Require a second successful fetch of the selected list before dropping a link.
        if missing.insert(entry).inserted {
            queued = true
            return false
        }
        return true
    }

    static func fetch(_ list: EKCalendar, from store: EKEventStore) async throws -> [EKReminder] {
        let predicate = store.predicateForReminders(in: [list])
        let reminders: [EKReminder] = try await withCheckedThrowingContinuation { continuation in
            _ = store.fetchReminders(matching: predicate) { @Sendable items in
                guard let items else { continuation.resume(throwing: Graph.Unavailable()); return }
                // EventKit reminders are non-Sendable. Only the main actor accesses them after this one-way handoff.
                nonisolated(unsafe) let batch = items
                continuation.resume(returning: batch)
            }
        }
        let listID = list.calendarIdentifier
        guard reminders.allSatisfy({ $0.calendar?.calendarIdentifier == listID }) else {
            throw Graph.Unavailable()
        }
        return reminders
    }

    private static func marker(graph: String, task: String) -> URL {
        URL(string: "logseq://apple-reminders/\(graph)/\(task)")!
    }

    private static func uuid(for identity: String) -> String {
        let bytes = Array(SHA256.hash(data: Data(identity.utf8)).prefix(16))
        return UUID(uuid: (bytes[0], bytes[1], bytes[2], bytes[3], bytes[4], bytes[5], bytes[6], bytes[7],
                           bytes[8], bytes[9], bytes[10], bytes[11], bytes[12], bytes[13], bytes[14], bytes[15]))
            .uuidString.lowercased()
    }

    private static func titleFingerprint(_ title: String) -> String {
        Data(SHA256.hash(data: Data(title.utf8))).base64EncodedString()
    }
}
#endif
