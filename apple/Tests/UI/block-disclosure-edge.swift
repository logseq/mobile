import SwiftUI
import UIKit
import WebKit
@testable import Logseq

@MainActor private final class TestDragSession: NSObject, UIDragSession, UIDropSession {
    var localContext: Any?
    var localDragSession: (any UIDragSession)? { self }
    var items: [UIDragItem] = []
    let allowsMoveOperation = true
    let isRestrictedToDraggingApplication = true
    let progress = Progress()
    var progressIndicatorStyle: UIDropSessionProgressIndicatorStyle = .none
    var windowPoint = CGPoint.zero

    func location(in view: UIView) -> CGPoint { view.convert(windowPoint, from: view.window) }
    func hasItemsConforming(toTypeIdentifiers typeIdentifiers: [String]) -> Bool { false }
    func canLoadObjects(ofClass aClass: any NSItemProviderReading.Type) -> Bool { false }
    func loadObjects(ofClass aClass: any NSItemProviderReading.Type,
                     completion: @escaping ([any NSItemProviderReading]) -> Void) -> Progress { progress }
}

@main struct CheckBlockDisclosureEdge {
    @MainActor static func main() async throws {
        let fixture = URL.temporaryDirectory.appendingPathComponent("journal-diagram.png")
        let imageSize = CGSize(width: 900, height: 480)
        let format = UIGraphicsImageRendererFormat()
        format.scale = 1
        let image = UIGraphicsImageRenderer(size: imageSize, format: format).image { context in
            UIColor.systemTeal.setFill()
            context.fill(CGRect(origin: .zero, size: imageSize))
        }
        guard let png = image.pngData() else { throw failure("Could not create the journal image") }
        try png.write(to: fixture)
        defer { try? FileManager.default.removeItem(at: fixture) }

        func snapshot(collapsed: Bool, media: String? = nil, cappedDrop: Bool = false) throws -> String {
            func block(_ uuid: String, _ title: String) -> [String: Any] {
                ["uuid": uuid, "title": title, "pageId": "today",
                 "journalTitle": "Nov 24th, 2026", "journalDay": 20261124]
            }
            func imageBlock(_ uuid: String, localPath: String? = nil) -> [String: Any] {
                var asset = block(uuid, "journal-diagram.png")
                asset["isAsset"] = true
                asset["assetType"] = "image/png"
                asset["imageDimensions"] = ["width": Int(imageSize.width), "height": Int(imageSize.height)]
                asset["localPath"] = localPath
                return ["block": asset, "depth": 3]
            }
            var rows: [[String: Any]] = [
                ["block": block("parent", "Tabs"), "depth": 0, "hasChildren": true, "isCollapsed": collapsed]
            ]
            if cappedDrop {
                rows.append(["block": block("destination", "Capped destination"), "depth": 24])
            } else if let media {
                let html = """
                <meta name="viewport" content="width=device-width, initial-scale=1">
                <body style="margin:0"><div id="wide" style="width:1600px;height:180px;background:teal">
                <video controls width="1600" height="180"></video></div>
                """
                var embed = block("media", "Wide embedded \(media)")
                let source = "data:text/html;base64," + Data(html.utf8).base64EncodedString()
                embed["markup"] = [["type": media, "embedURL": source]]
                rows.append(["block": embed, "depth": 24, "hasChildren": true])
            } else if !collapsed {
                rows += [
                    ["block": block("child", "Journals"), "depth": 1],
                    ["block": block("branch", "Journal notes"), "depth": 1, "hasChildren": true],
                    ["block": block("nested", "Implementation details"), "depth": 2, "hasChildren": true],
                    imageBlock("unavailable-image"),
                    imageBlock("local-image", localPath: fixture.path)
                ]
            }
            let result: [String: Any] = ["graphName": "Work", "selectedGraphId": "work", "outlinerRows": rows]
            return String(decoding: try JSONSerialization.data(withJSONObject: ["ok": true, "result": result]), as: UTF8.self)
        }

        let collapsedSnapshot = try snapshot(collapsed: true)
        let expandedSnapshot = try snapshot(collapsed: false)
        let dropSnapshot = try snapshot(collapsed: true, cappedDrop: true)
        var collapsed = true
        var observedDrop: String?
        let runtime = LGRuntime(native: LGCoreNativeCaller(), effectExecutor: LGCoreEffectExecutor(callCore: { request in
            if let data = request.params.payload?.data(using: .utf8),
               let effect = try? JSONSerialization.jsonObject(with: data) as? [String: Any] {
                if effect["kind"] as? String == "toggle-outliner-collapsed", effect["text"] as? String == "parent" {
                    collapsed.toggle()
                } else if effect["kind"] as? String == "drop-outliner-blocks", effect["text"] as? String == "destination" {
                    observedDrop = effect["metadata"] as? String
                    return dropSnapshot
                }
            }
            return collapsed ? collapsedSnapshot : expandedSnapshot
        }))
        try runtime.applyCoreResponse(collapsedSnapshot)
        try runtime.start(platformCode: 2, hostCode: 2, authenticationCode: 3)
        try runtime.applyHostUpdate(kind: "graph-loading", payload: "false")
        let scene = UIApplication.shared.connectedScenes.compactMap { $0 as? UIWindowScene }.first!
        let window = UIWindow(windowScene: scene)
        window.rootViewController = UIHostingController(rootView: LGRendererRoot(renderer: runtime.renderer))
        window.makeKeyAndVisible()
        defer { runtime.stop(); window.isHidden = true }

        func views(_ view: UIView) -> [UIView] { [view] + view.subviews.flatMap(views) }
        func control(_ identifier: String) -> UIView? {
            views(window).first { $0.accessibilityIdentifier == identifier && !$0.isHidden }
        }

        func checkedDisclosure(_ id: String) throws -> UIButton {
            guard let disclosure = control("button.outliner.collapse." + id) as? UIButton,
                  let arrow = disclosure.imageView else { throw failure("Missing disclosure control for \(id)") }
            let arrowFrame = arrow.convert(arrow.bounds, to: window)
            // On a compact viewport, the existing row margin and glyph inset leave 14 points.
            let gap = window.bounds.maxX - arrowFrame.maxX
            guard abs(gap - 14) <= 1 else { throw failure("Unexpected arrow inset for \(id): \(gap)") }
            for distance: CGFloat in [12, 6, 2] {
                for offset: CGFloat in [-6, 0, 6] {
                    let point = CGPoint(x: window.bounds.maxX - distance, y: arrowFrame.midY + offset)
                    guard window.hitTest(point, with: nil) === disclosure else {
                        throw failure("The disclosure missed a tap \(distance) points from the trailing edge at y=\(point.y)")
                    }
                }
            }
            return disclosure
        }

        try await Task.sleep(for: .milliseconds(700))
        for initiallyCollapsed in [true, false] {
            guard collapsed == initiallyCollapsed else { throw failure("Unexpected collapse state") }
            let screenshot = UIGraphicsImageRenderer(bounds: window.bounds).image { _ in
                window.drawHierarchy(in: window.bounds, afterScreenUpdates: true)
            }
            try FileManager.default.createDirectory(at: .documentsDirectory, withIntermediateDirectories: true)
            let phase = initiallyCollapsed ? "collapsed" : "expanded"
            try screenshot.pngData()?.write(to: URL.documentsDirectory.appendingPathComponent("journal-\(phase).png"))
            let disclosure = try checkedDisclosure("parent")
            if !initiallyCollapsed {
                _ = try checkedDisclosure("branch")
                _ = try checkedDisclosure("nested")
                guard let child = control("outliner.block-action.child") else { throw failure("Missing expanded child") }
                let trailingGap = window.bounds.maxX - child.convert(child.bounds, to: window).maxX
                guard abs(trailingGap - 8) <= 1 else { throw failure("Unexpected leaf content inset: \(trailingGap)") }
            }
            disclosure.sendActions(for: .touchUpInside)
            await runtime.drainEffectsForTesting()
            try await Task.sleep(for: .milliseconds(350))
            let child = control("outliner.block-action.child")
            guard collapsed != initiallyCollapsed,
                  (child != nil) == initiallyCollapsed else {
                throw failure("The edge target must toggle the block's child visibility")
            }
        }
        for media in ["iframe", "video"] {
            try runtime.applyCoreResponse(snapshot(collapsed: false, media: media))
            try await Task.sleep(for: .milliseconds(700))
            let webViews = views(window).compactMap { $0 as? WKWebView }
            guard let embed = webViews.first(where: { $0.bounds.width > 0 && !$0.isHidden }) else {
                throw failure("Missing \(media) preview")
            }
            let frame = embed.convert(embed.bounds, to: window)
            let screenWidth = window.bounds.width
            guard frame.minX >= 0, frame.maxX <= screenWidth - 44 else {
                throw failure("\(media) exceeded the row content area: \(frame)")
            }
            var wideContentLoaded = false
            for _ in 0..<30 {
                if (try? await embed.evaluateJavaScript("document.getElementById('wide')?.offsetWidth ?? 0")) as? Int == 1600 {
                    wideContentLoaded = true
                    break
                }
                try await Task.sleep(for: .milliseconds(100))
            }
            guard wideContentLoaded else {
                throw failure("The oversized \(media) fixture did not load")
            }
            _ = try checkedDisclosure("parent")
            let screenshot = UIGraphicsImageRenderer(bounds: window.bounds).image { _ in
                window.drawHierarchy(in: window.bounds, afterScreenUpdates: true)
            }
            try screenshot.pngData()?.write(to: URL.documentsDirectory.appendingPathComponent("journal-\(media).png"))
        }
        try runtime.applyCoreResponse(dropSnapshot)
        try await Task.sleep(for: .milliseconds(350))
        guard let source = control("outliner.block-action.parent")?.superview as? OutlinerTextRowView,
              let target = control("outliner.block-action.destination")?.superview as? OutlinerTextRowView,
              let drag = source.interactions.compactMap({ $0 as? UIDragInteraction }).first,
              let drop = target.interactions.compactMap({ $0 as? UIDropInteraction }).first,
              let sourceDelegate = drag.delegate as? OutlinerBlockInteractions,
              let targetDelegate = drop.delegate as? OutlinerBlockInteractions else {
            throw failure("Missing drag interactions on the journal rows")
        }
        let session = TestDragSession()
        let targetPoint = target.convert(CGPoint(x: target.leadingInset + 38, y: target.bounds.midY), to: window)
        session.windowPoint = CGPoint(x: targetPoint.x - 32, y: targetPoint.y)
        session.items = sourceDelegate.dragInteraction(drag, itemsForBeginning: session)
        session.windowPoint = targetPoint
        guard target.leadingInset < 24 * 22,
              targetDelegate.dropInteraction(drop, sessionDidUpdate: session).operation == .move else {
            throw failure("The fixture must produce a rightward drag onto a capped row")
        }
        targetDelegate.dropInteraction(drop, performDrop: session)
        await runtime.drainEffectsForTesting()
        guard observedDrop == "inside" else { throw failure("The capped row must receive a child drop") }

        let retryLabel = Button("Retry image") {}
            .frame(minHeight: 44)
            .environment(\.dynamicTypeSize, .accessibility3)
        let retryHeight = UIHostingController(rootView: retryLabel)
            .sizeThatFits(in: CGSize(width: 100, height: 1_000)).height
        let preview = LGInlineImage.placeholder(size: CGSize(width: 326, height: 37), fitsContent: true) {
            retryLabel
        }
        let previewHeight = UIHostingController(rootView: preview)
            .sizeThatFits(in: CGSize(width: 100, height: 1_000)).height
        guard previewHeight >= retryHeight else { throw failure("The wide image preview clipped the retry action") }

        print("PASS: nested images, video and iframe previews leave room for Journal disclosure controls")
    }

    static func failure(_ message: String) -> NSError {
        NSError(domain: "BlockDisclosureEdge", code: 1, userInfo: [NSLocalizedDescriptionKey: message])
    }
}
