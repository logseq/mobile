#if os(iOS)
@preconcurrency import EventKit
import SwiftUI

struct AppleRemindersRequest: Identifiable {
    let id = UUID()
    let graphName: String
    let task: String?
}

struct AppleRemindersSettings: View {
    let request: AppleRemindersRequest
    let sync: AppleRemindersSync

    @Environment(\.dismiss) private var dismiss
    @State private var lists: [EKCalendar] = []
    @State private var selectedList: String?
    @State private var link: AppleRemindersGraph.Link?
    @State private var loading = false
    @State private var failed = false

    var body: some View {
        NavigationStack {
            Form {
                Section {
                    LabeledContent { Text(request.graphName) } label: { label("Graph") }
                    if let list = sync.listName {
                        LabeledContent { Text(list) } label: { label("Reminders list") }
                    }
                }
                switch sync.status {
                case .off: setup
                case .waiting: Text(taskReminderLocalized("Waiting for graph sync…"))
                case .otherDevice: Text(taskReminderLocalized("Another device manages Apple Reminders for this graph."))
                case .paused:
                    Text(taskReminderLocalized("Apple Reminders sync is paused."))
                    Button(action: { perform(sync.disconnect) }) { label("Disable sync") }
                case .active:
                    if let task = request.task { taskActions(task) }
                    else {
                        Button(action: { perform(sync.disconnect) }) { label("Disable sync") }
                    }
                }
                if failed { Text(taskReminderLocalized("Check Reminders access and the selected list, then try again.")) }
                if loading { ProgressView() }
            }
            .disabled(loading)
            .navigationTitle(taskReminderLocalized("Apple Reminders"))
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .confirmationAction) {
                    Button(action: { dismiss() }) { label("Done") }
                }
            }
        }
        .task(id: sync.status) {
            if let task = request.task {
                link = try? await sync.taskLink(task)
            }
        }
    }

    @ViewBuilder private var setup: some View {
        if lists.isEmpty {
            Button(action: {
                perform { lists = try await sync.writableLists() }
            }) { label("Choose a Reminders list") }
        } else {
            Picker(selection: $selectedList) {
                label("Select a list").tag(String?.none)
                ForEach(lists, id: \.calendarIdentifier) { list in
                    Text(list.title).tag(Optional(list.calendarIdentifier))
                }
            } label: { label("Reminders list") }
            Text(taskReminderLocalized("Task titles, schedules, deadlines, priorities, and completion can sync through your Apple account."))
            Button(action: {
                guard let list = lists.first(where: { $0.calendarIdentifier == selectedList }) else { return }
                perform { try await sync.connect(list: list) }
            }) { label("Enable sync") }
                .disabled(selectedList == nil)
        }
    }

    @ViewBuilder private func taskActions(_ task: String) -> some View {
        if sync.conflictedTasks.contains(task) {
            label("This task repeats in both apps. Remove one repeat rule to resume syncing dates and completion.")
        }
        if let link, link.state == .linked || link.state == .exporting {
            label("Reminded by Apple")
            Button(action: {
                perform {
                    try await sync.setLinked(task: task, linked: false)
                    self.link = try await sync.taskLink(task)
                }
            }) { label("Unlink task") }
        } else {
            if link?.state == .removed { label("Apple reminder removed") }
            Button(action: {
                perform {
                    try await sync.setLinked(task: task, linked: true)
                    link = try await sync.taskLink(task)
                }
            }) { label("Add to Apple Reminders") }
        }
    }

    private func label(_ key: String) -> Text { Text(taskReminderLocalized(key)) }

    private func perform(_ action: @escaping @MainActor () async throws -> Void) {
        loading = true
        failed = false
        Task {
            defer { loading = false }
            do { try await action() }
            catch { failed = true }
        }
    }
}
#endif
