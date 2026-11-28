import SwiftUI
import UIKit
@testable import LUIAppleBackend
@testable import Logseq

@MainActor private struct BotMentionEffects: LGEffectExecuting {
    static let botID = "25376367-2819-40cf-b976-f3188018c744"

    func execute(_ effect: LGEffect) async -> LGEffectResolution {
        guard effect.kind == "bots" else {
            return LGEffectResolution(succeeded: true, message: "", output: .discard)
        }
        let command = (try? JSONSerialization.jsonObject(with: Data(effect.text.utf8))) as? [String: Any]
        if command?["route"] as? String == "/bots" {
            return LGEffectResolution(succeeded: true, message:
                #"{"ok":true,"result":{"bots":{"route":"/bots","bots":[{"id":"\#(Self.botID)","name":"Fixture Bot"}]}}}"#)
        }
        return LGEffectResolution(succeeded: true, message:
            #"{"ok":true,"result":{"bots":{"route":"/bots/\#(Self.botID)","bot":{"id":"\#(Self.botID)","name":"Fixture Bot"},"agents":[{"name":"codex","available":true},{"name":"devin","available":true}]}}}"#)
    }
}

@main @MainActor struct BotComposerMentionsCheck {
    static func main() async throws {
        let runtime = LGRuntime(native: LGCoreNativeCaller(), effectExecutor: BotMentionEffects())
        try runtime.applyCoreResponse(#"{"ok":true,"result":{"selectedGraphId":"bot-mentions","graphName":"Bot mentions","isGraphUnlocked":true,"outlinerRows":[]}}"#)
        try runtime.start(platformCode: 2, hostCode: 2, authenticationCode: 3)
        try runtime.applyHostUpdate(kind: "graph-loading", payload: "false")
        guard let scene = UIApplication.shared.connectedScenes.compactMap({ $0 as? UIWindowScene }).first else {
            throw fail("Missing simulator scene")
        }
        let window = UIWindow(windowScene: scene)
        window.rootViewController = UIHostingController(rootView: LGRendererRoot(renderer: runtime.renderer))
        window.makeKeyAndVisible()
        defer { window.isHidden = true; window.rootViewController = nil; runtime.stop() }

        let backend = runtime.renderer.backend
        func descendants(_ id: Int) -> [Int] {
            [id] + (backend.model(id: id)?.children ?? backend.extensionModel(id: id)?.children ?? [])
                .flatMap(descendants)
        }
        func find(_ identifier: String) -> Int? {
            backend.rootIDs.flatMap(descendants).first {
                backend.model(id: $0)?.property(.accessibilityIdentifier)?.stringValue == identifier
            }
        }
        func press(_ identifier: String) async throws {
            let id = try await wait(identifier) { find(identifier) }
            try backend.performPress(node: id)
        }
        func textViews(_ view: UIView) -> [UITextView] {
            if let field = view as? UITextView { return [field] }
            return view.subviews.flatMap(textViews)
        }
        func composer() -> UITextView? {
            textViews(window).first(where: \.isFirstResponder)
        }
        func requireDraft(_ text: String) async throws -> UITextView {
            do {
                return try await wait("Focused composer should contain \(text.debugDescription)") {
                    guard let field = composer(), field.text == text else { return nil }
                    return field
                }
            } catch {
                let wireText = backend.rootIDs.flatMap(descendants)
                    .compactMap { backend.extensionModel(id: $0) }
                    .first { $0.identifier == "native-bot-composer" }?.property("text")
                let fields = textViews(window).map { ($0.text ?? "") + ($0.isFirstResponder ? " [focused]" : "") }
                print("Composer model: \(String(describing: wireText)); native: \(fields); picker: \(find("bots.mention-picker") != nil)")
                throw error
            }
        }

        try await press("tab.bottom.bots")
        try await press("bots.bot." + BotMentionEffects.botID)
        try await press("bots.pick-agent")
        let field = try await requireDraft("@")
        try await press("bots.agent.codex")
        let selected = try await requireDraft("@Codex ")
        guard selected === field else { throw fail("Mention selection replaced the focused input") }

        field.insertText("Inspect the layout ")
        try await press("bots.pick-agent")
        try await press("bots.agent.devin")
        let completed = try await requireDraft("@Codex Inspect the layout @Devin ")

        completed.insertText("检查输入 @Co")
        _ = try await requireDraft("@Codex Inspect the layout @Devin 检查输入 @Co")
        try await press("bots.agent.codex")
        _ = try await requireDraft("@Codex Inspect the layout @Devin 检查输入 @Codex ")

        print("PASS: Selecting an Agent inserts its mention into the focused native composer and preserves existing text")
    }

    private static func wait<T>(_ message: String, _ sample: () -> T?) async throws -> T {
        let deadline = ContinuousClock.now + .seconds(5)
        repeat {
            if let value = sample() { return value }
            try await Task.sleep(for: .milliseconds(20))
        } while ContinuousClock.now < deadline
        throw fail(message)
    }

    private static func fail(_ message: String) -> NSError {
        NSError(domain: "BotComposerMentions", code: 1, userInfo: [NSLocalizedDescriptionKey: message])
    }
}
