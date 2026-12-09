#if os(iOS)
import LUIAppleBackend
import LogseqModel
import Observation
import SwiftUI
import UIKit

@MainActor
enum LGTaskDateSheetExtension {
    static let identifier = "native-task-date-sheet"
    static let fingerprint = "lui-extension-v1|22:native-task-date-sheet|profiles:android/kotlin,ios/swiftui|standard-children:0|children:|properties:7:payload:string:required:none|events:5:clear[],6:choose[5:value:string:required],6:submit[5:value:string:required],7:dismiss[]"

    static func register(in registry: LUIAppleExtensionRegistry) throws {
        try registry.register(LUIAppleExtension(
            identifier: identifier,
            fingerprint: fingerprint,
            properties: [.init(name: "payload", kind: .string, isRequired: true)],
            events: [
                .init(name: "clear", fields: []),
                .init(name: "choose", fields: [.init(name: "value", kind: .string, isRequired: true)]),
                .init(name: "submit", fields: [.init(name: "value", kind: .string, isRequired: true)]),
                .init(name: "dismiss", fields: [])
            ]
        ) { context in
            let _ = context.revision
            guard case let .string(payload) = context.property("payload"),
                  let state = try? JSONDecoder().decode(LGTaskDateSheetState.self, from: Data(payload.utf8))
            else { return AnyView(EmptyView()) }
            return AnyView(LGTaskDatePresentation(context: context, state: state))
        })
    }
}

struct LGTaskDateSheetState: Decodable, Equatable {
    struct RepeatOptions: Decodable, Equatable {
        struct Choice: Decodable, Equatable, Identifiable {
            let id: String
            let label: String
        }

        let title: String
        let selection: String
        let value: String
        let choices: [Choice]
    }

    let title: String
    let clearTitle: String
    let submitTitle: String
    let mixedTitle: String
    let value: Int?
    let ready: Bool
    let waiting: Bool
    let canClear: Bool
    let mixed: Bool
    let error: String?
    let repeatOptions: RepeatOptions?
    let reminderPresets: [String]?
    let reminderStatus: String?
    let reminderTime: Int?
    let reminderClearTitle: String?
    let reminderScheduled: Int?
    let reminderChangeNote: String?
    let reminderNotificationsBlocked: Bool?
    let reminderSettingsTitle: String?
    let reminderBlockedTitle: String?

    var selection: Date? {
        value.map { Date(timeIntervalSince1970: Double($0) / 1000) }
    }
}

struct LGTaskDateSheetDetent: CustomPresentationDetent {
    static func height(in context: Context) -> CGFloat? {
        // Allow a six-week month, the search field, and the task date actions.
        min(500, context.maxDetentValue)
    }
}

@MainActor @Observable
final class LGTaskDateSheetRequest: Identifiable {
    let id = UUID()
    let context: LUIAppleExtensionViewContext
    var state: LGTaskDateSheetState

    init(context: LUIAppleExtensionViewContext, state: LGTaskDateSheetState) {
        self.context = context
        self.state = state
    }
}

private struct LGTaskDatePresentation: View {
    let context: LUIAppleExtensionViewContext
    let state: LGTaskDateSheetState
    @Environment(\.lgPlatformPresentation) private var coordinator
    @State private var request: LGTaskDateSheetRequest?

    var body: some View {
        Color.clear
            .frame(width: 0, height: 0)
            .allowsHitTesting(false)
            .onAppear {
                let request = LGTaskDateSheetRequest(context: context, state: state)
                self.request = request
                coordinator?.presentTaskDateSheet(request)
            }
            .onChange(of: state) { _, state in request?.state = state }
            .onDisappear {
                if let request { coordinator?.dismissTaskDateSheet(request) }
            }
    }
}

struct LGTaskDateSheet: View {
    let request: LGTaskDateSheetRequest
    @Environment(\.calendar) private var calendar
    @FocusState private var editingInput: Bool
    @State private var input = ""
    @State private var reminderDate: Date?
    @State private var selectedPreset: Int?
    private var context: LUIAppleExtensionViewContext { request.context }
    private var state: LGTaskDateSheetState { request.state }
    private var enabled: Bool { state.ready && !state.waiting }
    private var canSubmit: Bool { enabled && !input.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty }

    var body: some View {
        Group {
            if let presets = state.reminderPresets, presets.count == 6 {
                reminderControls(presets)
            } else {
                taskDateControls
            }
        }
    }

    private func reminderControls(_ presets: [String]) -> some View {
        List {
            Section {
                if let status = state.reminderStatus { Text(status) }
                if let time = state.reminderTime {
                    Text(Date(timeIntervalSince1970: Double(time) / 1000).formatted(date: .abbreviated, time: .shortened))
                        .foregroundStyle(.secondary)
                }
                if let error = state.error { Text(error).foregroundStyle(.red) }
                if state.reminderNotificationsBlocked == true {
                    Text(state.reminderBlockedTitle ?? "").foregroundStyle(.secondary)
                    Button(state.reminderSettingsTitle ?? "") {
                        if let url = URL(string: UIApplication.openSettingsURLString) { UIApplication.shared.open(url) }
                    }
                }
            } header: { Text(state.title) }
            Section {
                ForEach(Array(presets.enumerated()), id: \.offset) { index, title in
                    Button { chooseReminderPreset(index) } label: {
                        HStack {
                            Text(title)
                            Spacer()
                            if selectedPreset == index { Image(systemName: "checkmark") }
                        }
                    }
                    .accessibilityAddTraits(selectedPreset == index ? .isSelected : [])
                }
                if selectedPreset == 5, let reminderDate {
                    DatePicker(state.title, selection: Binding(
                        get: { self.reminderDate ?? reminderDate },
                        set: { self.reminderDate = $0 }
                    ))
                }
            }
            if state.canClear {
                Button(state.reminderClearTitle ?? state.clearTitle) {
                    try? context.emit(name: "clear", values: [:])
                }
            }
        }
        .safeAreaInset(edge: .bottom) {
            if let reminderDate {
                let time = Int(reminderDate.timeIntervalSince1970 * 1000)
                VStack(alignment: .leading, spacing: 6) {
                    HStack {
                        Text(reminderDate.formatted(date: .abbreviated, time: .shortened))
                        Spacer()
                        Button(state.submitTitle) {
                            try? context.emit(name: "choose", values: ["value": .string(String(time))])
                        }
                        .buttonStyle(.borderedProminent)
                        .disabled(reminderDate <= .now || state.reminderNotificationsBlocked == true)
                    }
                    if let scheduled = state.reminderScheduled, scheduled != time, let note = state.reminderChangeNote {
                        Text(note).font(.footnote).foregroundStyle(.secondary)
                    }
                }
                .padding(.horizontal, 20)
                .padding(.vertical, 8)
                .background(.regularMaterial)
            }
        }
        .disabled(!enabled)
        .accessibilityIdentifier("sheet.task-reminders")
    }

    private func chooseReminderPreset(_ index: Int) {
        let now = Date.now
        selectedPreset = index
        switch index {
        case 0: reminderDate = now.addingTimeInterval(20 * 60)
        case 1: reminderDate = now.addingTimeInterval(60 * 60)
        case 2: reminderDate = now.addingTimeInterval(3 * 60 * 60)
        case 3, 4:
            let days = index == 3 ? 1 : 7
            reminderDate = calendar.date(byAdding: .day, value: days, to: now).flatMap {
                calendar.date(bySettingHour: 9, minute: 0, second: 0, of: $0)
            }
        default:
            reminderDate = reminderDate ?? state.selection.flatMap { $0 > now ? $0 : nil }
                ?? now.addingTimeInterval(60 * 60)
        }
    }

    private var taskDateControls: some View {
        VStack(spacing: 0) {
            HStack(spacing: 12) {
                Image(systemName: "magnifyingglass")
                    .foregroundStyle(.secondary)
                    .accessibilityHidden(true)
                TextField(state.title, text: $input)
                    .focused($editingInput)
                    .submitLabel(.done)
                    .onSubmit(submit)
                    .accessibilityIdentifier("task-dates.input")
                if !input.isEmpty {
                    Button(action: submit) {
                        Image(systemName: "checkmark").frame(width: 44, height: 44)
                    }
                    .buttonStyle(.plain)
                    .foregroundStyle(.tint)
                    .disabled(!canSubmit)
                    .accessibilityLabel(state.submitTitle)
                    .accessibilityIdentifier("task-dates.submit")
                }
            }
            .padding(.leading, 20)
            .padding(.trailing, 12)
            .frame(minHeight: 50)
            .disabled(!enabled)

            Divider()

            if let error = state.error {
                Text(error)
                    .font(.footnote)
                    .foregroundStyle(.red)
                    .frame(maxWidth: .infinity, alignment: .leading)
                    .padding(.horizontal, 16)
                    .padding(.vertical, 8)
                    .accessibilityIdentifier("task-dates.error")
            }

            if state.ready {
                ScrollView {
                    VStack(spacing: 0) {
                        LGTaskCalendar(selection: state.selection, onSelect: choose)
                            .padding(.horizontal, 16)
                            .padding(.bottom, 8)
                            .disabled(!enabled)
                        if state.mixed && state.error == nil {
                            Text(state.mixedTitle)
                                .font(.footnote)
                                .foregroundStyle(.secondary)
                                .frame(maxWidth: .infinity, alignment: .leading)
                                .padding(.horizontal, 16)
                        }
                        dateActions
                    }
                }
                .scrollBounceBehavior(.basedOnSize)
                .scrollIndicators(.hidden)
            } else {
                Spacer()
                if state.waiting {
                    ProgressView().accessibilityIdentifier("task-dates.loading")
                }
                Spacer()
            }
        }
        .accessibilityElement(children: .contain)
        .accessibilityIdentifier("sheet.task-dates")
    }

    @ViewBuilder
    private var dateActions: some View {
        if let options = state.repeatOptions {
            Menu {
                ForEach(options.choices) { choice in
                    Button {
                        editingInput = false
                        try? context.emit(name: "choose", values: ["value": .string("repeat:\(choice.id)")])
                    } label: {
                        if choice.id == options.selection {
                            Label(choice.label, systemImage: "checkmark")
                        } else {
                            Text(choice.label)
                        }
                    }
                }
            } label: {
                HStack {
                    Label(options.title, systemImage: "repeat")
                    Spacer()
                    Text(options.value)
                        .foregroundStyle(.secondary)
                    Image(systemName: "chevron.up.chevron.down")
                        .font(.caption)
                        .foregroundStyle(.secondary)
                }
                .frame(minHeight: 44)
                .padding(.horizontal, 12)
            }
            .foregroundStyle(.primary)
            .disabled(!enabled)
            .accessibilityIdentifier("task-dates.repeat")
            .padding(.horizontal, 12)
        }

        if state.canClear {
            Button {
                editingInput = false
                try? context.emit(name: "clear", values: [:])
            } label: {
                Text(state.clearTitle)
                    .frame(maxWidth: .infinity, minHeight: 44, alignment: .leading)
                    .padding(.horizontal, 12)
                    .background(.primary.opacity(0.04), in: RoundedRectangle(cornerRadius: 12))
                    .contentShape(Rectangle())
            }
            .buttonStyle(.plain)
            .foregroundStyle(.secondary)
            .disabled(!enabled)
            .opacity(enabled ? 1 : 0.45)
            .accessibilityIdentifier("task-dates.clear")
            .padding(.horizontal, 12)
            .padding(.bottom, 4)
        }
    }

    private func choose(_ day: Date) {
        var gregorian = Calendar(identifier: .gregorian)
        gregorian.timeZone = calendar.timeZone
        let parts = gregorian.dateComponents([.era, .year, .month, .day], from: day)
        guard parts.era == 1, let year = parts.year, let month = parts.month, let date = parts.day else { return }
        editingInput = false
        try? context.emit(name: "choose", values: ["value": .string(String(year * 10000 + month * 100 + date))])
    }

    private func submit() {
        guard canSubmit else { return }
        try? context.emit(name: "submit", values: ["value": .string(input)])
    }
}

private struct LGTaskCalendar: UIViewRepresentable {
    let selection: Date?
    let onSelect: (Date) -> Void
    @Environment(\.calendar) private var calendar
    @Environment(\.locale) private var locale
    @Environment(\.isEnabled) private var isEnabled

    func makeCoordinator() -> Coordinator { Coordinator() }

    func makeUIView(context: Context) -> UICalendarView {
        let view = UICalendarView()
        view.calendar = calendar
        view.locale = locale
        view.timeZone = calendar.timeZone
        view.tintColor = UIColor(LogseqThemePolicy.accent)
        view.wantsDateDecorations = false
        view.accessibilityIdentifier = "task-dates.calendar"
        view.selectionBehavior = context.coordinator.selection
        view.visibleDateComponents = dateComponents(selection ?? Date())
        return view
    }

    func updateUIView(_ view: UICalendarView, context: Context) {
        context.coordinator.onSelect = onSelect
        view.isUserInteractionEnabled = isEnabled
        let selected = selection.map(dateComponents)
        if context.coordinator.selection.selectedDate != selected {
            context.coordinator.selection.selectedDate = selected
        }
    }

    func sizeThatFits(_ proposal: ProposedViewSize, uiView: UICalendarView, context: Context) -> CGSize? {
        guard let width = proposal.width else { return nil }
        return uiView.systemLayoutSizeFitting(
            CGSize(width: width, height: 0),
            withHorizontalFittingPriority: .required,
            verticalFittingPriority: .fittingSizeLevel
        )
    }

    private func dateComponents(_ date: Date) -> DateComponents {
        calendar.dateComponents([.calendar, .era, .year, .month, .day], from: date)
    }

    final class Coordinator: NSObject, UICalendarSelectionSingleDateDelegate {
        lazy var selection = UICalendarSelectionSingleDate(delegate: self)
        var onSelect: ((Date) -> Void)?

        func dateSelection(_ selection: UICalendarSelectionSingleDate, didSelectDate components: DateComponents?) {
            if let date = components?.date { onSelect?(date) }
        }
    }
}
#endif
