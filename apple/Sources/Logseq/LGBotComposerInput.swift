#if os(iOS)
import LUIAppleBackend
import SwiftUI

@MainActor
struct LGBotComposerInput: View {
    static func register(in registry: LUIAppleExtensionRegistry) throws {
        try registry.register(LUIAppleExtension(
            identifier: "native-bot-composer",
            fingerprint: "lui-extension-v1|19:native-bot-composer|profiles:ios/swiftui|standard-children:0|children:|properties:11:placeholder:string:required:none,13:focus-request:bool:required:none,13:text-revision:int:required:none,4:text:string:required:none,5:label:string:required:none|events:6:change[5:value:string:required]",
            properties: [
                .init(name: "text", kind: .string, isRequired: true),
                .init(name: "text-revision", kind: .int, isRequired: true),
                .init(name: "focus-request", kind: .bool, isRequired: true),
                .init(name: "placeholder", kind: .string, isRequired: true),
                .init(name: "label", kind: .string, isRequired: true),
            ],
            events: [.init(name: "change", fields: [.init(name: "value", kind: .string, isRequired: true)])]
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
    @FocusState private var focused: Bool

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
        TextField("", text: binding, prompt: Text(verbatim: stringProperty("placeholder")), axis: .vertical)
            .textFieldStyle(.plain)
            .lineLimit(1...6)
            .frame(maxWidth: .infinity, minHeight: 36, alignment: .leading)
            .accessibilityLabel(Text(verbatim: stringProperty("label")))
            .accessibilityIdentifier("bots.composer")
            .focused($focused)
            .onAppear { if focusRequest { focused = true } }
            .onChange(of: focusRequest) { _, _ in focused = true }
            .onChange(of: source) { previous, next in
                // Mention edits are authoritative. Intermediate typing echoes can arrive
                // while the user is still typing and must leave newer input intact.
                if previous.revision != next.revision || next.text == text || !awaitingEcho || next.text.isEmpty {
                    text = next.text
                    awaitingEcho = false
                }
            }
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
#endif
