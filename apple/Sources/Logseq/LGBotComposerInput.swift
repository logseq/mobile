#if os(iOS)
import LUIAppleBackend
import SwiftUI
import UIKit

@MainActor
struct LGBotComposerInput: View {
    static func register(in registry: LUIAppleExtensionRegistry) throws {
        try registry.register(LUIAppleExtension(
            identifier: "native-bot-composer",
            fingerprint: "lui-extension-v1|19:native-bot-composer|profiles:android/kotlin,ios/swiftui|standard-children:0|children:|properties:11:placeholder:string:required:none,13:focus-request:bool:required:none,13:text-revision:int:required:none,4:text:string:required:none,5:caret:int:required:none,5:label:string:required:none|events:5:caret[6:offset:int:required],6:change[5:value:string:required]",
            properties: [
                .init(name: "text", kind: .string, isRequired: true),
                .init(name: "caret", kind: .int, isRequired: true),
                .init(name: "text-revision", kind: .int, isRequired: true),
                .init(name: "focus-request", kind: .bool, isRequired: true),
                .init(name: "placeholder", kind: .string, isRequired: true),
                .init(name: "label", kind: .string, isRequired: true),
            ],
            events: [
                .init(name: "change", fields: [.init(name: "value", kind: .string, isRequired: true)]),
                .init(name: "caret", fields: [.init(name: "offset", kind: .int, isRequired: true)]),
            ]
        ) { context in
            AnyView(LGBotComposerInput(context: context))
        })
    }

    private struct Draft: Equatable {
        let text: String
        let revision: Int
    }

    private let context: LUIAppleExtensionViewContext
    @State private var text: String
    @State private var awaitingEcho = false
    @State private var selectionOffset: Int?

    private init(context: LUIAppleExtensionViewContext) {
        self.context = context
        let initial: String = if case let .string(value) = context.property("text") { value } else { "" }
        _text = State(initialValue: initial)
    }

    var body: some View {
        let _ = context.revision
        let revision: Int = if case let .int(value) = context.property("text-revision") { value } else { 0 }
        let source = Draft(text: stringProperty("text"), revision: revision)
        let focusRequest = context.property("focus-request") == .bool(true)
        ZStack(alignment: .topLeading) {
            if text.isEmpty {
                Text(verbatim: stringProperty("placeholder"))
                    .foregroundStyle(.secondary)
                    .padding(.top, 7)
                    .accessibilityHidden(true)
                    .allowsHitTesting(false)
            }
            LGBotTextView(
                text: binding,
                revision: revision,
                caret: caretOffset,
                focusRequest: focusRequest,
                label: stringProperty("label"),
                onCaret: { offset in
                    guard offset != selectionOffset else { return }
                    selectionOffset = offset
                    try? context.emit(name: "caret", values: ["offset": .int(offset)])
                }
            )
        }
        .frame(maxWidth: .infinity, minHeight: 36, alignment: .leading)
        .onChange(of: source) { previous, next in
            // Mention edits are authoritative. Intermediate typing echoes can arrive
            // while the user is still typing and must leave newer input intact.
            if previous.revision != next.revision || next.text == text || !awaitingEcho || next.text.isEmpty {
                text = next.text
                if previous.revision != next.revision, case let .int(caret) = context.property("caret") {
                    selectionOffset = min(max(caret, 0), text.utf16.count)
                }
                awaitingEcho = false
            }
        }
    }

    private var caretOffset: Int {
        if case let .int(offset) = context.property("caret") { return offset }
        return text.utf16.count
    }

    private var binding: Binding<String> {
        Binding(get: { text }, set: { next in
            guard next != text, context.isUserInteractionEnabled else { return }
            text = next
            awaitingEcho = true
            try? context.emit(name: "change", values: ["value": .string(next)])
        })
    }

    private func stringProperty(_ name: String) -> String {
        guard case let .string(value) = context.property(name) else { return "" }
        return value
    }
}
private struct LGBotTextView: UIViewRepresentable {
    @Binding var text: String
    let revision: Int
    let caret: Int
    let focusRequest: Bool
    let label: String
    let onCaret: (Int) -> Void

    func makeCoordinator() -> Coordinator { Coordinator(self) }

    func makeUIView(context: Context) -> UITextView {
        let view = UITextView()
        view.delegate = context.coordinator
        view.font = .preferredFont(forTextStyle: .body)
        view.adjustsFontForContentSizeCategory = true
        view.backgroundColor = .clear
        view.textColor = .label
        view.textContainer.lineFragmentPadding = 0
        view.textContainerInset = .init(top: 7, left: 0, bottom: 7, right: 0)
        view.accessibilityIdentifier = "bots.composer"
        view.setContentCompressionResistancePriority(.defaultLow, for: .horizontal)
        return view
    }

    func updateUIView(_ view: UITextView, context: Context) {
        let coordinator = context.coordinator
        coordinator.editor = self
        view.accessibilityLabel = label
        let revisionChanged = coordinator.revision != revision
        if view.text != text || revisionChanged {
            coordinator.applying = true
            if view.text != text { view.text = text }
            let position = min(max(caret, 0), text.utf16.count)
            view.selectedRange = NSRange(location: position, length: 0)
            coordinator.applying = false
            coordinator.revision = revision
            view.invalidateIntrinsicContentSize()
        }
        if focusRequest != coordinator.focusRequest {
            coordinator.focusRequest = focusRequest
            Task { @MainActor [weak view] in view?.becomeFirstResponder() }
        }
    }

    func sizeThatFits(_ proposal: ProposedViewSize, uiView: UITextView, context: Context) -> CGSize? {
        guard let width = proposal.width, width > 0 else { return nil }
        let maximum = 6 * (uiView.font?.lineHeight ?? 20) + uiView.textContainerInset.top + uiView.textContainerInset.bottom
        let size = uiView.sizeThatFits(CGSize(width: width, height: .greatestFiniteMagnitude))
        return CGSize(width: width, height: max(36, min(size.height, maximum)))
    }

    final class Coordinator: NSObject, UITextViewDelegate {
        var editor: LGBotTextView
        var revision: Int?
        var focusRequest = false
        var applying = false

        init(_ editor: LGBotTextView) { self.editor = editor }

        func textViewDidChange(_ view: UITextView) {
            guard !applying else { return }
            editor.text = view.text
            editor.onCaret(view.selectedRange.location)
            view.invalidateIntrinsicContentSize()
        }

        func textViewDidChangeSelection(_ view: UITextView) {
            guard !applying else { return }
            editor.onCaret(view.selectedRange.location)
        }
    }
}

@MainActor
struct LGBotTimePicker: View {
    let context: LUIAppleExtensionViewContext

    static func register(in registry: LUIAppleExtensionRegistry) throws {
        try registry.register(LUIAppleExtension(
            identifier: "bot-time-picker",
            fingerprint: "lui-extension-v1|15:bot-time-picker|profiles:android/kotlin,ios/swiftui|standard-children:0|children:|properties:13:preview-label:string:required:none,4:hour:int:required:none,4:zone:string:required:none,5:label:string:required:none,6:minute:int:required:none,7:weekday:int:required:none,8:disabled:bool:required:none|events:6:choose[4:hour:int:required,6:minute:int:required]",
            properties: [
                .init(name: "label", kind: .string, isRequired: true),
                .init(name: "preview-label", kind: .string, isRequired: true),
                .init(name: "zone", kind: .string, isRequired: true),
                .init(name: "weekday", kind: .int, isRequired: true),
                .init(name: "hour", kind: .int, isRequired: true),
                .init(name: "minute", kind: .int, isRequired: true),
                .init(name: "disabled", kind: .bool, isRequired: true),
            ],
            events: [.init(name: "choose", fields: [
                .init(name: "hour", kind: .int, isRequired: true),
                .init(name: "minute", kind: .int, isRequired: true),
            ])]
        ) { context in AnyView(LGBotTimePicker(context: context)) })
    }

    var body: some View {
        let _ = context.revision
        let hour = number("hour")
        let minute = number("minute")
        let clock = Calendar(identifier: .gregorian)
        let utc = TimeZone.gmt
        let time = Binding<Date> {
            Date(timeIntervalSince1970: Double(hour * 3600 + minute * 60))
        } set: { value in
            let parts = clock.dateComponents(in: utc, from: value)
            guard let hour = parts.hour, let minute = parts.minute else { return }
            try? context.emit(name: "choose", values: ["hour": .int(hour), "minute": .int(minute)])
        }
        VStack(alignment: .leading, spacing: 6) {
            DatePicker(selection: time, displayedComponents: [.hourAndMinute]) {
                Text(verbatim: string("label"))
            }
            .environment(\.timeZone, utc)
            .accessibilityIdentifier("bots.rule.time")
            .disabled(context.property("disabled") == .bool(true))
            if let preview = nextRun(hour: hour, minute: minute) {
                Text(verbatim: string("preview-label") + " · " + preview)
                    .font(.footnote)
                    .foregroundStyle(.secondary)
            }
        }
        .padding(.vertical, 6)
    }

    private func nextRun(hour: Int, minute: Int) -> String? {
        guard let zone = TimeZone(identifier: string("zone")) else { return nil }
        var calendar = Calendar(identifier: .gregorian)
        calendar.timeZone = zone
        let components = DateComponents(hour: hour, minute: minute, weekday: number("weekday") + 1)
        guard let date = calendar.nextDate(after: .now, matching: components, matchingPolicy: .strict)
        else { return nil }
        let formatter = DateFormatter()
        formatter.timeZone = zone
        formatter.setLocalizedDateFormatFromTemplate("EEE MMM d j:mm z")
        return formatter.string(from: date)
    }

    private func number(_ name: String) -> Int {
        if case let .int(value) = context.property(name) { value } else { 0 }
    }

    private func string(_ name: String) -> String {
        if case let .string(value) = context.property(name) { value } else { "" }
    }
}
#endif
