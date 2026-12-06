import Foundation
import SwiftUI
import UIKit
import LogseqModel
@testable import Logseq
@testable import LUIAppleBackend

@main struct FeedbackMobileApp: App {
    private let probe = FeedbackMobileProbe()
    var body: some Scene {
        WindowGroup {
            LGRendererRoot(renderer: probe.runtime.renderer)
                .task { await probe.run() }
        }
    }
}

@MainActor final class FeedbackMobileProbe {
    let runtime: LGRuntime
    let router: LGPlatformCommandRouter
    let scenario = ProcessInfo.processInfo.environment["LOGSEQ_FEEDBACK_SCENARIO"] ?? "navigation"
    let directory = URL.documentsDirectory
    var observations: [String: Bool] = [:]
    var measurements: [String: Double] = [:]
    let selectedSnapshot: String
    let notificationFixture: [[String: Any]]?
    private var step = 0
    private static let prefix = "f0000000-0000-4000-8000-"
    static func uuid(_ number: Int) -> String { prefix + String(format: "%012d", number) }

    static func call(_ action: String?, _ payload: String? = nil, path: String? = nil) -> String {
        LogseqStore.callForLaunch(LogseqRPCRequest(method: action == nil ? "open" : "dispatch",
            params: LogseqRPCParams(action: action, payload: payload, path: path)))
    }
    static func encoded(_ value: [String: Any]) -> String {
        String(decoding: try! JSONSerialization.data(withJSONObject: value), as: UTF8.self)
    }
    static func recentNotifications(in directory: URL) throws -> [[String: Any]] {
        let data = try Data(contentsOf: directory.appendingPathComponent("graphs/feedback/notifications.json"))
        let templates = try JSONSerialization.jsonObject(with: data) as! [[String: Any]]
        let now = Int(Date().timeIntervalSince1970 * 1_000)
        let day = 24 * 60 * 60 * 1_000
        let path = directory.appendingPathComponent("release-diagram.png")
        let format = UIGraphicsImageRendererFormat()
        format.scale = 1
        let diagram = UIGraphicsImageRenderer(size: CGSize(width: 320, height: 100), format: format).image { context in
            UIColor(red: 0.09, green: 0.34, blue: 0.41, alpha: 1).setFill()
            context.fill(CGRect(x: 0, y: 0, width: 320, height: 100))
            NSString(string: "Release diagram").draw(at: CGPoint(x: 22, y: 32), withAttributes: [
                .font: UIFont.systemFont(ofSize: 27, weight: .medium),
                .foregroundColor: UIColor(red: 0.61, green: 0.83, blue: 0.83, alpha: 1),
            ])
        }
        try diagram.pngData()!.write(to: path)
        return templates.map { template in
            var item = template
            item["createdAt"] = now - (item["ageDays"] as! Int) * day
            if var preview = item["preview"] as? [String: Any], preview["isAsset"] as? Bool == true {
                preview["localPath"] = path.path
                item["preview"] = preview
            }
            return item
        } + (0..<40).map { index in
            ["id": "feed-follow-up-\(index)", "target": uuid(17), "actor": "Robin", "kind": "reaction",
             "emoji": "thumbsup", "title": "Checklist follow-up \(index)", "createdAt": now - 8 * day - index]
        }
    }
    static func withInbox(_ inbox: [[String: Any]]?, in response: String) -> String {
        guard let inbox,
              var envelope = (try? JSONSerialization.jsonObject(with: Data(response.utf8))) as? [String: Any],
              var result = envelope["result"] as? [String: Any],
              var collaboration = result["collaboration"] as? [String: Any] else { return response }
        collaboration["inbox"] = inbox
        result["collaboration"] = collaboration
        envelope["result"] = result
        return encoded(envelope)
    }
    init() {
        setbuf(stdout, nil)
        UserDefaults.standard.set("feedback", forKey: "logseq.selectedGraphId")
        _ = Self.call(nil, path: directory.appendingPathComponent("logseq.sqlite").path)
        let catalogURL = ProcessInfo.processInfo.environment["LOGSEQ_FEEDBACK_CATALOG_URL"] ?? "http://127.0.0.1:1"
        let token: String
        switch scenario {
        case "comments", "reactions", "notifications":
            let actor = Data(Self.encoded(["sub": Self.uuid(31), "cognito:username": "Taylor"]).utf8)
                .base64EncodedString().replacingOccurrences(of: "=", with: "")
                .replacingOccurrences(of: "+", with: "-").replacingOccurrences(of: "/", with: "_")
            token = "offline.\(actor).fixture"
        case "responsiveness": token = "feedback-test-token"
        default: token = ""
        }
        _ = Self.call("configure", Self.encoded(["graphId":"feedback", "baseUrl":catalogURL, "token":token]))
        let graph = directory.appendingPathComponent("graphs/feedback")
        let opened = Self.call("openGraph", Self.encoded(["graphId":"feedback",
            "activePath":graph.appendingPathComponent("graph.sqlite").path,
            "checkpointPath":graph.appendingPathComponent("sync.checkpoint").path,"isEncrypted":false]))
        try? Data(opened.utf8).write(to: directory.appendingPathComponent("feedback-startup.json"))
        precondition(opened.contains("\"ok\":true"), opened)
        let selected: Int
        switch scenario {
        case "code-language", "special-block", "android-controls": selected = 2
        case "attachment-refresh", "image-parent", "image-retry", "numbered-lists": selected = 3
        case "youtube": selected = 4
        case "math": selected = 5
        case "comments", "reactions", "notifications": selected = 7
        default: selected = 1
        }
        let response = Self.call("selectPage", Self.uuid(selected))
        let inbox = scenario == "notifications" ? try! Self.recentNotifications(in: directory) : nil
        notificationFixture = inbox
        selectedSnapshot = response
        router = LGPlatformCommandRouter(setClipboardText: { _ in }, performHaptic: { _ in }, present: { _ in })
        let pushEffects = LGPlatformEffectHandler(saveSettings: { _ in },
            runtimeLog: LogseqRuntimeLog(capacity: 1), copyText: { _ in }, signOut: {},
            pushPreference: { value in
                try await LGDiscussionPush.shared.setPreferences(value, sessionToken: nil)
            })
        runtime = LGRuntime(native: LGCoreNativeCaller(), effectExecutor: LGCoreEffectExecutor(callCore: { request in
            Self.withInbox(inbox, in: await LogseqCore.callAsync(request))
        },
            platformEffect: { effect in
                if effect.kind == "push-preference" { return await pushEffects.execute(effect) }
                return .init(succeeded: true, message: "", output: .discard)
            }),
            platformCommandHandler: router)
        try! runtime.applyCoreResponse(Self.withInbox(inbox, in: opened))
        try! runtime.applyCoreResponse(Self.withInbox(inbox, in: response))
        try! runtime.applyHostUpdate(kind: "local-graph-ids", payload: #"["feedback"]"#)
        try! runtime.start(platformCode: 2, hostCode: 2, authenticationCode: 3)
        try! runtime.applyHostUpdate(kind: "graph-loading", payload: "false")
    }
    private var backend: LUIAppleBackend { runtime.renderer.backend }
    private func descendants(_ id: Int) -> [Int] {
        [id] + (backend.model(id: id)?.children ?? backend.extensionModel(id: id)?.children ?? []).flatMap(descendants)
    }
    private func find(_ identifier: String) -> Int? {
        backend.rootIDs.flatMap(descendants).first {
            backend.model(id: $0)?.property(.accessibilityIdentifier)?.stringValue == identifier
        }
    }
    private func press(_ identifier: String) throws {
        guard let id = find(identifier) else { throw NSError(domain: "Feedback", code: 1,
            userInfo: [NSLocalizedDescriptionKey:"Missing control: " + identifier]) }
        try backend.performPress(node: id)
    }
    private func extensionEvent(_ identifier: String, _ name: String, _ values: [String: LUIExtensionValue]) throws {
        guard let id = backend.rootIDs.flatMap(descendants).first(where: { backend.extensionModel(id: $0)?.identifier == identifier }) else {
            throw NSError(domain: "Feedback", code: 2, userInfo: [NSLocalizedDescriptionKey:"Missing extension: " + identifier])
        }
        runtime.renderer.receiveForTesting(LGRendererEvent(kind: .extension, nodeID: id,
            extensionIdentifier: identifier, extensionName: name, extensionValues: values))
    }
    private func pause() async {
        try? await Task.sleep(for: .seconds(2))
        step += 1
        if let window = UIApplication.shared.connectedScenes.compactMap({ $0 as? UIWindowScene }).flatMap({ $0.windows }).first(where: \.isKeyWindow) {
            let image = UIGraphicsImageRenderer(bounds: window.bounds).image { _ in window.drawHierarchy(in: window.bounds, afterScreenUpdates: true) }
            try? image.pngData()?.write(to: directory.appendingPathComponent("feedback-\(scenario)-\(step).png"))
        }
    }
    func run() async {
        do {
            await pause()
            switch scenario {
            case "language":
                try runtime.applyHostUpdate(kind: "settings", payload: #"{"appearance":"system","language":"system","systemLanguage":"zh-CN","spellCheck":true,"autoCorrection":true,"sidebarTabs":[],"baseURL":"http://127.0.0.1:1","version":"QA","revision":"feedback"}"#)
                try press("button.sidebar"); await pause()
                try press("button.sidebar.settings"); await pause()
                if let id = find("sheet.settings") { observations["system-language"] = backend.model(id: id)?.property(.text)?.stringValue == "设置" }
            case "code-language":
                observations["picker"] = find("button.outliner.code-language." + Self.uuid(12)) != nil
                if observations["picker"] == true {
                    try press("button.outliner.code-language.option.python"); await pause()
                }
            case "special-block", "android-controls":
                try extensionEvent("outliner-block-row", "edit", ["uuid": .string(Self.uuid(12))]); await pause()
                observations["continuation"] = find("button.outliner.placeholder." + Self.uuid(2)) != nil
            case "attachment-refresh", "image-parent", "image-retry":
                try extensionEvent("outliner-block-row", "edit", ["uuid": .string(Self.uuid(13))]); await pause()
                try press("button.outliner.editor.camera"); await pause()
                let image = UIGraphicsImageRenderer(size: CGSize(width: 640, height: 360)).image { c in
                    UIColor.systemGreen.setFill(); c.fill(CGRect(x: 0, y: 0, width: 640, height: 360))
                    ("Captured photo" as NSString).draw(at: CGPoint(x: 60, y: 150), withAttributes: [.font: UIFont.systemFont(ofSize: 48), .foregroundColor: UIColor.white])
                }
                let file = directory.appendingPathComponent("captured.png"); try image.pngData()!.write(to: file)
                let response = Self.call("addAsset", Self.encoded(["uuid":Self.uuid(30),"title":"Captured photo.png",
                    "assetType":"png","assetSize":(try Data(contentsOf: file)).count,"assetChecksum":"feedback-photo",
                    "localPath":file.path,"targetBlockId":Self.uuid(13)]))
                try Data(response.utf8).write(to: directory.appendingPathComponent("feedback-import.json"))
                try runtime.applyCoreResponse(response); await pause()
                observations["import"] = response.contains("\"ok\":true")
                observations["editor-dismissed"] = !backend.rootIDs.flatMap(descendants).contains {
                    backend.extensionModel(id: $0)?.identifier == "outliner-editor"
                }
                let envelope = try JSONSerialization.jsonObject(with: Data(response.utf8)) as? [String: Any]
                let result = envelope?["result"] as? [String: Any]
                let rows = result?["outlinerRows"] as? [[String: Any]] ?? []
                let imageBlock = rows.first?["block"] as? [String: Any]
                let localPath = imageBlock?["localPath"] as? String ?? ""
                observations["offline-local-preview"] = FileManager.default.fileExists(atPath: localPath)
                let preview = Self.call("prepareAssetDownload", Self.encoded(["uuid":imageBlock?["uuid"] as? String ?? Self.uuid(13), "assetType":"png"]))
                let previewEnvelope = try JSONSerialization.jsonObject(with: Data(preview.utf8)) as? [String: Any]
                let previewResult = previewEnvelope?["result"] as? [String: Any]
                observations["no-network-download"] = previewResult?["localPath"] as? String == localPath && previewResult?["request"] == nil
                observations["no-empty-parent"] = rows.count == 1 && (rows.first?["block"] as? [String: Any])?["isAsset"] as? Bool == true
                if find("button.outliner.editor.hideKeyboard") != nil {
                    try press("button.outliner.editor.hideKeyboard"); await pause()
                }
            case "search-tags":
                try extensionEvent("native-search-presentation", "present", [:]); await pause()
                try extensionEvent("native-search-presentation", "query-changed", ["query":.string("#code")]); await pause()
                observations["code-tag"] = backend.rootIDs.flatMap(descendants).contains { backend.model(id: $0)?.property(.text)?.stringValue == "Code" }
            case "search-toolbar":
                try extensionEvent("native-search-presentation", "present", [:]); await pause()
                try extensionEvent("native-search-presentation", "query-changed", ["query":.string("print")]); await pause()
                try press("search.result." + Self.uuid(12)); await pause()
                try extensionEvent("outliner-block-row", "edit", ["uuid":.string(Self.uuid(12))]); await pause()
                observations["editor-toolbar"] = find("toolbar.outliner.editor") != nil
            case "numbered-lists":
                try extensionEvent("outliner-block-row", "edit", ["uuid": .string(Self.uuid(13))])
                await pause()
                func focusedEditor(in view: UIView) -> UITextView? {
                    if let editor = view as? UITextView, editor.isFirstResponder { return editor }
                    return view.subviews.lazy.compactMap { focusedEditor(in: $0) }.first
                }
                func editor() throws -> UITextView {
                    let windows = UIApplication.shared.connectedScenes.compactMap { $0 as? UIWindowScene }
                        .flatMap(\.windows)
                    guard let view = windows.lazy.compactMap({ focusedEditor(in: $0) }).first else {
                        throw NSError(domain: "NumberedLists", code: 1,
                                      userInfo: [NSLocalizedDescriptionKey: "The native editor lost focus"])
                    }
                    return view
                }
                func type(_ value: String, into view: UITextView) {
                    if view.delegate?.textView?(view, shouldChangeTextIn: view.selectedRange, replacementText: value) != false {
                        view.insertText(value)
                    }
                }
                let source = try editor()
                type("Release checklist", into: source)
                type("\n", into: source)
                // Send the prefix and content before the next editor can mount.
                for key in ["1", ".", " ", "Draft release notes"] { type(key, into: source) }
                await pause()
                let first = try editor()
                observations["buffered-prefix-keeps-content"] = first.text == "Draft release notes"
                type("\n", into: first)
                type("Publish the build", into: first)
                await pause()
                let second = try editor()
                observations["return-keeps-typing-and-focus"] = second.text == "Publish the build"
                try press("button.outliner.editor.hideKeyboard")
                await pause()
                func markers() -> [String: String] {
                    var result: [String: String] = [:]
                    for id in backend.rootIDs.flatMap(descendants) {
                        guard let row = backend.extensionModel(id: id), row.identifier == "outliner-block-row",
                              case let .string(payload) = row.property("payload"),
                              let fields = try? JSONSerialization.jsonObject(with: Data(payload.utf8)) as? [String: Any],
                              let title = fields["title"] as? String, let marker = fields["listMarker"] as? String else { continue }
                        result[title] = marker
                    }
                    return result
                }
                func visibleMarker(_ view: UIView, text: String) -> Bool {
                    if let button = view as? UIButton, !button.isHidden, button.accessibilityValue == text { return true }
                    return view.subviews.contains { visibleMarker($0, text: text) }
                }
                let windows = UIApplication.shared.connectedScenes.compactMap { $0 as? UIWindowScene }.flatMap(\.windows)
                observations["visible-numbering"] = ["1.", "2."].allSatisfy { marker in
                    windows.contains { visibleMarker($0, text: marker) }
                }
                let reselected = Self.call("selectPage", Self.uuid(3))
                try runtime.applyCoreResponse(reselected)
                await pause()
                observations["persisted-numbering"] = markers() == ["Draft release notes": "1.", "Publish the build": "2."]
            case "navigation":
                try runtime.applyHostUpdate(kind: "open-node", payload: "\"" + Self.uuid(1) + "\""); await pause()
                try extensionEvent("outliner-block-row", "open-node", ["uuid":.string(Self.uuid(6))]); await pause()
                try runtime.applyHostUpdate(kind: "open-node", payload: "\"" + Self.uuid(1) + "\""); await pause()
            case "responsiveness":
                _ = Self.call("configure", Self.encoded(["graphId":"",
                    "baseUrl":ProcessInfo.processInfo.environment["LOGSEQ_FEEDBACK_CATALOG_URL"]!, "token":"feedback-test-token"]))
                let executor = LGCoreEffectExecutor()
                Task { _ = await executor.execute(LGEffect(id: 99999, kind: "refresh-graphs", text: "")) }
                try await Task.sleep(for: .milliseconds(300))
                let started = ProcessInfo.processInfo.systemUptime
                try press("button.sidebar")
                while find("button.sidebar.settings") == nil && ProcessInfo.processInfo.systemUptime - started < 8 {
                    try await Task.sleep(for: .milliseconds(40))
                }
                try press("button.sidebar.settings")
                while find("sheet.settings") == nil && ProcessInfo.processInfo.systemUptime - started < 10 {
                    try await Task.sleep(for: .milliseconds(40))
                }
                let elapsed = ProcessInfo.processInfo.systemUptime - started
                measurements["settings-open-ms"] = elapsed * 1000
                observations["controls-responsive"] = find("sheet.settings") != nil && elapsed < 2
                await pause()
            case "youtube":
                let envelope = try JSONSerialization.jsonObject(with: Data(selectedSnapshot.utf8)) as? [String: Any]
                let rows = (envelope?["result"] as? [String: Any])?["outlinerRows"] as? [[String: Any]] ?? []
                observations["embedded-video"] = rows.contains { row in
                    let markup = (row["block"] as? [String: Any])?["markup"] as? [[String: Any]] ?? []
                    return markup.contains { $0["type"] as? String == "video" }
                }
            case "comments":
                let draft = "I'll add the **checklist**."
                observations["starts-collapsed"] = find("outliner.comment." + Self.uuid(19)) == nil
                try press("comments.toggle." + Self.uuid(17))
                await pause()
                observations["comment-panel"] = find("outliner.comment." + Self.uuid(19)) != nil
                try press("comments.toggle." + Self.uuid(17))
                try extensionEvent("outliner-block-row", "menu-action", ["payload": .string("select")])
                await pause()
                try press("button.outliner.selection.comment")
                await pause()
                if let node = find("field.comment") {
                    observations["empty-send-disabled"] = find("button.comment.post")
                        .flatMap { backend.model(id: $0) }?.isEnabled == false
                    try backend.performTextChange(node: node, text: draft)
                    try await Task.sleep(for: .milliseconds(400))
                    try extensionEvent("native-navigation-stack", "dismiss-composer", [:])
                    await pause()
                    try press("button.outliner.selection.comment")
                    await pause()
                    observations["draft-restored"] = find("field.comment").flatMap {
                        backend.model(id: $0)?.property(.text)?.stringValue
                    } == draft
                    try press("button.comment.post")
                    await pause()
                }
                observations["posted-inline"] = backend.rootIDs.flatMap(descendants).contains {
                    guard let block = backend.extensionModel(id: $0), block.identifier == "outliner-block-content",
                          case .string("read-only") = block.property("interaction"),
                          case let .string(title) = block.property("title"), title == draft,
                          case let .string(markup) = block.property("markup-json") else { return false }
                    return markup.contains("\"emphasis\"") && markup.contains("checklist")
                }
            case "reactions":
                observations["reaction"] = find("reaction.block." + Self.uuid(17) + ".+1") != nil
                try extensionEvent("outliner-block-row", "menu-action", ["payload": .string("select")])
                await pause()
                observations["picker-available"] = find("button.outliner.selection.reaction") != nil
                try press("button.outliner.selection.reaction")
                await pause()
                try press("reaction.heart")
                await pause()
                observations["added-inline"] = find("reaction.block." + Self.uuid(17) + ".heart") != nil
            case "tasks-empty":
                try press("tab.bottom.tasks")
                await pause()
                func emptyMessage() -> String? {
                    find("tasks.empty").flatMap { backend.model(id: $0)?.property(.text)?.stringValue }
                }
                observations["today-empty"] = emptyMessage() == "No tasks to show"
                try press("tasks.tab.upcoming")
                await pause()
                observations["upcoming-empty"] = emptyMessage() == "No upcoming tasks"
            case "notifications":
                let tab = "tab.bottom.notifications"
                func tabLabel() -> String? {
                    find(tab).flatMap { backend.model(id: $0)?.property(.accessibilityLabel)?.stringValue }
                }
                observations["tab-unread"] = tabLabel()?.contains("Unread notifications") == true
                try press(tab)
                await pause()
                let list = find("screen.notifications")
                observations["activity-list"] = find("notification.feed-asset") != nil
                observations["one-month-window"] = find("notification.feed-old") == nil
                observations["virtual-window"] = find("notification.feed-follow-up-39") == nil
                observations["rich-comment"] = find("notification.comment.feed-comment") != nil
                let metadata = find("notification.meta.feed-comment").flatMap { backend.model(id: $0) }
                let caption = metadata?.property(.text)?.stringValue ?? ""
                observations["compact-metadata"] = caption.hasPrefix("Robin · ") && !caption.contains("Commented")
                    && metadata?.property(.textAlignment)?.stringValue == "start"
                observations["local-date-time"] = caption.range(of: #" · [A-Za-z]+ [0-9]+ [0-9]{2}:[0-9]{2}$"#,
                    options: .regularExpression) != nil
                let preview = find("notification.preview.feed-asset")
                observations["asset-renderer"] = preview.map { descendants($0).contains {
                    backend.extensionModel(id: $0)?.identifier == "outliner-block-content"
                } } == true
                try press("button.notifications.read-all")
                await pause()
                observations["tab-read"] = tabLabel() == "Notifications"
                try press("notification.feed-comment")
                await pause()
                observations["opened-inline"] = find("outliner.comment." + Self.uuid(19)) != nil
                try extensionEvent("native-navigation-stack", "back", ["count": .int(1)])
                await pause()
                observations["returned-to-inbox"] = find("notification.feed-asset") != nil
                try press("notification.feed-page")
                await pause()
                observations["opened-page"] = find("screen.node") != nil && find("sheet.comments") == nil
                try extensionEvent("native-navigation-stack", "back", ["count": .int(1)])
                await pause()
                func inboxScrollView() -> UIScrollView? {
                    let windows = UIApplication.shared.connectedScenes.compactMap { $0 as? UIWindowScene }.flatMap(\.windows)
                    guard let window = windows.first(where: \.isKeyWindow) else { return nil }
                    // The Duo can keep additional scrollers attached behind the visible destination.
                    let stableArea = CGPoint(x: window.bounds.width * 0.25, y: window.bounds.midY)
                    var ancestor = window.hitTest(stableArea, with: nil)
                    while let view = ancestor {
                        if let scroll = view as? UIScrollView, scroll.isScrollEnabled,
                           scroll.bounds.height > 250, scroll.contentSize.height > scroll.bounds.height * 2 {
                            return scroll
                        }
                        ancestor = view.superview
                    }
                    return nil
                }
                let scroll = inboxScrollView()
                scroll?.setContentOffset(CGPoint(x: 0, y: 1_680), animated: false)
                await pause()
                let offset = scroll?.contentOffset.y ?? 0
                measurements["inbox-offset-before-switch"] = Double(offset)
                observations["scrolled-inbox"] = offset > 700
                try press("tab.bottom.home")
                await pause()
                try press(tab)
                await pause()
                observations["retained-list"] = list != nil && find("screen.notifications") == list
                let returnedOffset = inboxScrollView()?.contentOffset.y ?? 0
                measurements["inbox-offset-after-switch"] = Double(returnedOffset)
                observations["retained-offset"] = abs(returnedOffset - offset) < 6
                let history = notificationFixture?.filter { ($0["ageDays"] as? Int ?? 0) > 30 } ?? []
                let oldActivity = Self.encoded(["ok":true, "result":["isCollaborationPatch":true,
                    "collaboration":["graphId":"feedback", "account":Self.uuid(31), "inbox":history]]])
                try runtime.applyCoreResponse(oldActivity)
                await pause()
                let recentOnly = "button.notifications.recent-only"
                func checked() -> Bool {
                    find(recentOnly).flatMap { backend.model(id: $0)?.property(.selected)?.boolValue } == true
                }
                observations["filter-checked"] = checked()
                observations["filtered-empty"] = find("notifications.empty") != nil
                try press(recentOnly)
                await pause()
                observations["one-year-window"] = !checked() && find("notification.feed-old") != nil
                    && find("notification.feed-archive") == nil && find("notifications.empty") == nil
                try press(recentOnly)
                await pause()
                observations["filter-restored"] = checked() && find("notifications.empty") != nil
            case "account-settings":
                try press("button.sidebar")
                await pause()
                try press("button.sidebar.settings")
                await pause()
                let window = UIApplication.shared.connectedScenes.compactMap { $0 as? UIWindowScene }
                    .flatMap(\.windows).first(where: \.isKeyWindow)
                let sheet = window?.rootViewController?.presentedViewController
                sheet?.sheetPresentationController?.selectedDetentIdentifier = .large
                await pause()
                if let screen = find("screen.settings"), let first = backend.model(id: screen)?.children.first {
                    observations["account-first"] = backend.model(id: first)?.property(.accessibilityIdentifier)?.stringValue == "label.settings.account"
                }
                observations["sign-out-red"] = find("button.sign-out").flatMap { backend.model(id: $0)?.property(.foreground)?.stringValue } == "red"
                func scrollViews(_ view: UIView) -> [UIScrollView] {
                    let current = (view as? UIScrollView).map { [$0] } ?? []
                    return current + view.subviews.flatMap(scrollViews)
                }
                let viewport = (sheet?.view).flatMap { scrollViews($0).first { $0.isScrollEnabled && $0.contentSize.height > $0.bounds.height + 100 } }
                if let viewport {
                    for _ in 0..<3 {
                        let bottom = viewport.contentSize.height - viewport.bounds.height + viewport.adjustedContentInset.bottom
                        viewport.setContentOffset(CGPoint(x: 0, y: bottom), animated: true)
                        await pause()
                    }
                }
                observations["scrolled-to-bottom"] = (viewport?.contentOffset.y ?? 0) > 100
            case "notification-settings":
                let push = LGDiscussionPush.shared
                try await push.setPreferences(.init(enabled: false, comments: true, reactions: true), sessionToken: nil)
                try runtime.applyHostUpdate(kind: "push-preference", payload: push.preferencePayload)
                try press("button.sidebar")
                await pause()
                try press("button.sidebar.settings")
                await pause()
                let window = UIApplication.shared.connectedScenes.compactMap { $0 as? UIWindowScene }
                    .flatMap(\.windows).first(where: \.isKeyWindow)
                window?.rootViewController?.presentedViewController?.sheetPresentationController?.selectedDetentIdentifier = .large
                await pause()
                guard let comments = find("switch.settings.push.comments"),
                      let reactions = find("switch.settings.push.reactions") else {
                    throw NSError(domain: "Feedback", code: 3,
                        userInfo: [NSLocalizedDescriptionKey: "Missing notification switches"])
                }
                try backend.performToggle(node: comments, checked: false)
                await pause()
                observations["comments-saved-separately"] = !push.preferences.comments && push.preferences.reactions
                try backend.performToggle(node: reactions, checked: false)
                await pause()
                try backend.performToggle(node: comments, checked: true)
                await pause()
                try runtime.applyHostUpdate(kind: "push-preference", payload: push.preferencePayload)
                observations["restored-preferences"] = push.preferences.comments && !push.preferences.reactions
                    && backend.model(id: comments)?.isChecked == true && backend.model(id: reactions)?.isChecked == false
            default: break
            }
            await pause()
            let result: [String:Any] = ["scenario":scenario,"observations":observations,"measurements":measurements,"error":runtime.lastError ?? ""]
            try JSONSerialization.data(withJSONObject: result, options:.prettyPrinted).write(to: directory.appendingPathComponent("feedback-result.json"))
        } catch {
            try? JSONSerialization.data(withJSONObject:["scenario":scenario,"failure":String(describing:error)]).write(to: directory.appendingPathComponent("feedback-result.json"))
        }
    }
}
