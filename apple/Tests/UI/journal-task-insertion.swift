import SwiftUI
import UIKit
@testable import LUIAppleBackend
@testable import Logseq

@MainActor private final class JournalInsertionEffects: LGEffectExecuting {
    let taskID = "today-task"
    var titles: [String]
    var editing = false
    var inserts = 0

    init(titles: [String]) { self.titles = titles }

    func snapshot(replacing previousCount: Int? = nil) throws -> String {
        func row(_ uuid: String, _ title: String, _ day: Int, _ page: String) -> [String: Any] {
            ["depth": 0, "block": ["uuid": uuid, "title": title, "pageId": page,
                                  "journalDay": day, "journalTitle": page]]
        }
        let task: [String: Any] = ["uuid": taskID, "title": "Scheduled task", "pageId": "source", "isTask": true]
        let agenda: [String: Any] = ["graphId": "demo", "page": "today", "day": 20261124,
                                     "enabled": true, "success": true,
                                     "today": [["uuid": taskID, "block": task, "scheduled": 20261124]]]
        let rows = titles.enumerated().map { row("block-\($0.offset)", $0.element, 20261124, "today") }
        var result: [String: Any] = [
            "selectedGraphId": "demo", "graphName": "Journal test",
            "outlinerRows": rows + [row("older", "Previous block", 20261123, "previous")],
            "emptyJournals": rows.isEmpty ? [["uuid": "today", "title": "today", "journalDay": 20261124]] : [],
            "journalTasks": agenda,
            "outlinerState": editing ? ["editing": ["uuid": "block-\(titles.count - 1)",
                                                     "title": titles.last ?? "", "caretUTF16Offset": titles.last?.utf16.count ?? 0]] : [:],
        ]
        if let previousCount {
            result.removeValue(forKey: "outlinerRows")
            result["isOutlinerPatch"] = true
            result["outlinerRowSplices"] = [["start": 0, "deleteCount": previousCount, "rows": rows]]
        }
        return String(decoding: try JSONSerialization.data(withJSONObject: ["ok": true, "result": result]), as: UTF8.self)
    }

    func execute(_ effect: LGEffect) async -> LGEffectResolution {
        let previousCount = titles.count
        switch effect.kind {
        case "add-root-block", "return-outliner-editor":
            inserts += 1
            titles.append("")
            editing = true
        case "change-outliner-text":
            titles[titles.count - 1] = effect.text
        default:
            return .init(succeeded: true, message: "", output: .discard)
        }
        return .init(succeeded: true, message: try! snapshot(replacing: previousCount))
    }
}

@main struct JournalTaskInsertionCheck {
    @MainActor static func main() async throws {
        for titles in [[], ["Existing block"]] {
            try await check(titles)
        }
        print("PASS: journal insertion and the Tasks tab are independent, and the bottom controls fit")
    }

    @MainActor static func check(_ titles: [String]) async throws {
        let effects = JournalInsertionEffects(titles: titles)
        let runtime = LGRuntime(native: LGCoreNativeCaller(), effectExecutor: effects)
        try runtime.applyCoreResponse(effects.snapshot())
        try runtime.start(platformCode: 2, hostCode: 2, authenticationCode: 3)
        try runtime.applyHostUpdate(kind: "graph-loading", payload: "false")
        let scene = UIApplication.shared.connectedScenes.compactMap { $0 as? UIWindowScene }.first!
        let window = UIWindow(windowScene: scene)
        window.rootViewController = UIHostingController(rootView: LGRendererRoot(renderer: runtime.renderer))
        window.makeKeyAndVisible()
        defer { runtime.stop(); window.isHidden = true; window.rootViewController = nil }
        let backend = runtime.renderer.backend
        func nodes(_ id: Int) -> [Int] {
            [id] + (backend.model(id: id)?.children ?? backend.extensionModel(id: id)?.children ?? []).flatMap(nodes)
        }
        func node(_ identifier: String) -> Int? {
            backend.rootIDs.flatMap(nodes).first {
                backend.model(id: $0)?.property(.accessibilityIdentifier)?.stringValue == identifier
            }
        }
        func views(_ view: UIView) -> [UIView] { [view] + view.subviews.flatMap(views) }
        func editor() -> UITextView? {
            views(window).compactMap { $0 as? UITextView }.first(where: \.isFirstResponder)
        }
        var frames: [Int: CGRect] = [:]
        backend.frameReportingEnabled = true
        backend.onFramesReport = { frames = $0 }
        func settle() async throws {
            await runtime.drainEffectsForTesting()
            try await Task.sleep(for: .milliseconds(450))
            backend.emitFramesSnapshot()
        }
        func press(_ identifier: String) throws {
            guard let id = node(identifier) else { throw failure("Missing " + identifier) }
            try backend.performPress(node: id)
        }
        func nativeTabBar() -> UITabBar? {
            views(window).compactMap { $0 as? UITabBar }.first
        }
        func frame(_ view: UIView) -> CGRect { view.convert(view.bounds, to: window) }
        func hits(_ control: UIControl, at point: CGPoint) -> Bool {
            guard let hit = window.hitTest(point, with: nil) else { return false }
            return hit === control || hit.isDescendant(of: control)
        }
        func nativeTabControls(in bar: UITabBar) -> [UIControl] {
            views(bar).compactMap { $0 as? UIControl }.filter { control in
                let bounds = frame(control)
                // A floating tab bar can also contain mirrored controls for its glass effect.
                return hits(control, at: CGPoint(x: bounds.midX, y: bounds.midY))
            }.sorted { frame($0).midX < frame($1).midX }
        }
        func selectTab(_ identifier: String) throws {
            guard #available(iOS 26, *) else {
                try press(identifier)
                return
            }
            guard let bar = nativeTabBar(), let items = bar.items,
                  let index = items.firstIndex(where: { $0.accessibilityIdentifier == identifier }) else {
                throw failure("Missing native tab " + identifier)
            }
            let controls = nativeTabControls(in: bar)
            guard controls.count == items.count else { throw failure("Missing native tab controls") }
            controls[index].sendActions(for: .primaryActionTriggered)
        }
        func checkAgenda(visible: Bool) throws {
            guard (node("journal-task.\(effects.taskID)") != nil) == visible else {
                throw failure(visible ? "Today's task must appear on the Tasks tab" : "Today's task must stay off the journal")
            }
        }
        func capture(_ name: String) throws {
            guard titles.isEmpty else { return }
            let image = UIGraphicsImageRenderer(bounds: window.bounds).image { _ in
                window.drawHierarchy(in: window.bounds, afterScreenUpdates: true)
            }
            try image.pngData()?.write(to: URL.documentsDirectory.appendingPathComponent(name + ".png"))
        }
        try await Task.sleep(for: .milliseconds(650))
        backend.emitFramesSnapshot()
        try checkAgenda(visible: false)
        let tabIdentifiers = ["tab.bottom.home", "tab.bottom.tasks", "tab.bottom.notifications"]
        let actions = ["button.search", "button.composer.expand"].compactMap { node($0).flatMap { frames[$0] } }
        let tabs: [CGRect]
        let lastTabFrame: CGRect
        if #available(iOS 26, *) {
            guard let bar = nativeTabBar(), bar.items?.map({ $0.accessibilityIdentifier ?? "" }) == tabIdentifiers else {
                throw failure("Missing rendered native bottom tabs")
            }
            let controls = nativeTabControls(in: bar)
            guard controls.count == tabIdentifiers.count, let lastTab = controls.last else {
                throw failure("Missing native tab controls")
            }
            lastTabFrame = frame(lastTab)
            tabs = try controls.map { control in
                let bounds = frame(control)
                let target = CGRect(x: bounds.midX - 22, y: bounds.midY - 22, width: 44, height: 44)
                let corners = [
                    CGPoint(x: target.minX, y: target.minY), CGPoint(x: target.maxX, y: target.minY),
                    CGPoint(x: target.minX, y: target.maxY), CGPoint(x: target.maxX, y: target.maxY),
                ]
                guard bounds.contains(target), corners.allSatisfy({ hits(control, at: $0) }) else {
                    throw failure("Native tab lacks a 44-point touch target at \(bounds)")
                }
                return target
            }
        } else {
            tabs = tabIdentifiers.compactMap { node($0).flatMap { frames[$0] } }
            guard tabs.count == tabIdentifiers.count, let lastTab = tabs.last else {
                throw failure("Missing rendered bottom tabs")
            }
            lastTabFrame = lastTab
        }
        let controls = tabs + actions
        guard actions.count == 2,
              zip(controls, controls.dropFirst()).allSatisfy({ $0.maxX <= $1.minX }),
              controls.allSatisfy({ $0.width >= 44 && $0.height >= 44 && window.bounds.contains($0) }),
              actions[0].minX - lastTabFrame.maxX > 8 else {
            throw failure("Expected two separate bottom groups with full touch targets: \(controls)")
        }
        try capture("bottom-navigation")
        try selectTab("tab.bottom.tasks")
        try await settle()
        try checkAgenda(visible: true)
        guard let screen = node("list.tasks"), let agenda = frames[screen],
              !agenda.isEmpty, window.bounds.intersects(agenda) else {
            throw failure("The Tasks list must be visible after switching tabs")
        }
        try capture("tasks")
        try press("button.composer.expand")
        try await settle()
        guard editor() != nil else { throw failure("Plus did not focus the composer on Tasks") }
        try capture("composer")
        guard let navigation = backend.rootIDs.flatMap(nodes).first(where: {
            backend.extensionModel(id: $0)?.identifier == "native-navigation-stack"
        }) else { throw failure("Missing native navigation") }
        try backend.performExtensionEvent(node: navigation, name: "dismiss-composer", values: [:])
        try await settle()
        try selectTab("tab.bottom.home")
        try await settle()
        try checkAgenda(visible: false)
        try press("button.outliner.placeholder.today")
        try await settle()
        guard effects.inserts == 1, let field = editor() else { throw failure("Add block did not open an editor") }
        field.insertText("New block")
        try await settle()
        if field.delegate?.textView?(field, shouldChangeTextIn: field.selectedRange, replacementText: "\n") ?? true {
            field.insertText("\n")
        }
        try await settle()
        guard effects.inserts == 2 else { throw failure("Return did not add the next block") }
        try checkAgenda(visible: false)
    }

    static func failure(_ message: String) -> NSError {
        NSError(domain: "JournalTaskInsertion", code: 1, userInfo: [NSLocalizedDescriptionKey: message])
    }
}
