import LUIAppleBackend
import SwiftUI

@MainActor
enum LGUIStateTweak {
    static func register(in registry: LUIAppleExtensionRegistry) throws {
        try registry.registerTweak(LUIAppleTweak(
            identifier: "ui-state",
            fingerprint: "lui-tweak-v1|8:ui-state|profiles:ios/swiftui|properties:13:editor-active:bool:required:none,17:presentation-kind:string:required:none,17:presentation-open:bool:required:none,6:screen:string:required:none",
            properties: [
                .init(name: "screen", kind: .string, isRequired: true),
                .init(name: "editor-active", kind: .bool, isRequired: true),
                .init(name: "presentation-open", kind: .bool, isRequired: true),
                .init(name: "presentation-kind", kind: .string, isRequired: true),
            ]
        ) { content, context in
            AnyView(LGUIStateContent(content: content, context: context))
        })
    }
}

private struct LGUIStateContent: View {
    let content: AnyView
    let context: LUIAppleExtensionViewContext

    private struct State: Equatable {
        let screen: String
        let editorActive: Bool
        let presentationOpen: Bool
        let presentationKind: String
    }

    var body: some View {
        let _ = context.revision
        let screen: String = if case let .string(value) = context.property("screen") { value } else { "unknown" }
        let presentationKind: String = if case let .string(value) = context.property("presentation-kind") { value } else { "unknown" }
        let state = State(screen: screen, editorActive: context.property("editor-active") == .bool(true),
                          presentationOpen: context.property("presentation-open") == .bool(true),
                          presentationKind: presentationKind)
        content
            #if os(iOS)
            .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .topLeading)
            .ignoresSafeArea(.keyboard, edges: state.presentationOpen ? .bottom : [])
            .onChange(of: state, initial: true) { _, state in
                LogseqCrashReporting.presentation(
                    .core, kind: state.presentationOpen ? (.init(rawValue: state.presentationKind) ?? .unknown) : nil,
                    screen: .init(rawValue: state.screen) ?? .unknown, editorActive: state.editorActive
                )
            }
            #endif
    }
}
