#if os(iOS)
import LUIAppleBackend
import SwiftUI
import UIKit

struct LGBackgroundRefreshControl: View {
    let label: String
    let message: String
    let dismiss: String
    let settings: String?
    @State private var showReminder = false
    @Environment(\.openURL) private var openURL

    static func register(in registry: LUIAppleExtensionRegistry) throws {
        try registry.register(LUIAppleExtension(
            identifier: "background-refresh-control",
            fingerprint: "lui-extension-v1|26:background-refresh-control|profiles:ios/swiftui|standard-children:0|children:|properties:5:label:string:required:none,7:message:string:required:none,7:dismiss:string:required:none,8:settings:string:optional:none|events:",
            properties: [
                .init(name: "label", kind: .string, isRequired: true),
                .init(name: "message", kind: .string, isRequired: true),
                .init(name: "dismiss", kind: .string, isRequired: true),
                .init(name: "settings", kind: .string, isRequired: false)
            ]
        ) { context in
            @MainActor func string(_ key: String) -> String? {
                guard case let .string(value) = context.property(key) else { return nil }
                return value
            }
            return AnyView(Self(label: string("label") ?? "", message: string("message") ?? "",
                                dismiss: string("dismiss") ?? "", settings: string("settings")))
        })
    }

    var body: some View {
        // Only iOS can enable refresh. An attempted change opens instructions.
        Toggle(label, isOn: Binding(get: { false }, set: { showReminder = $0 }))
            .accessibilityIdentifier("switch.settings.background-app-refresh")
            .alert(label, isPresented: $showReminder) {
                if let settings, let url = URL(string: UIApplication.openSettingsURLString) {
                    Button(settings) { openURL(url) }
                }
                Button(dismiss, role: .cancel) {}
            } message: {
                Text(message)
            }
    }
}
#endif
