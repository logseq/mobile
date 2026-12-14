import Foundation
import SwiftUI
import UIKit
@testable import Logseq
@testable import LUIAppleBackend

@main struct CheckOutlinerRow {
    @MainActor static func main() async throws {
        let payload: [String: Any] = [
            "uuid": "row", "title": "Visible title", "markup": [], "depth": 2,
            "hasChildren": true, "collapsed": false, "isAsset": false,
            "assetType": "", "localPath": "", "youtubeURL": "", "completed": false,
            "selected": false, "opensAsPage": false, "journalBullet": false,
            "syncFailed": true, "status": ["uuid": "todo", "title": "Todo", "icon": "app:task-todo"],
            "statuses": [["uuid": "todo", "title": "Todo", "icon": "app:task-todo"]],
            "tags": [["uuid": "tag", "title": "Project"]]
        ]
        let encoded = String(decoding: try JSONSerialization.data(withJSONObject: payload), as: UTF8.self)
        let registry = try LGExtensionRegistry.makeRegistry()
        let backend = try LUIAppleBackend(appIcons: LGIconPolicy.icons, extensionRegistry: registry)
        let ops: [[String: Any]] = [
            ["op": "create-extension", "id": 1, "identifier": OutlinerRowExtension.identifier, "fingerprint": OutlinerRowExtension.fingerprint],
            ["op": "set-extension-prop", "id": 1, "property": "payload", "value": encoded]
        ]
        try backend.apply(json: String(decoding: try JSONSerialization.data(withJSONObject: ["generation": 1, "ops": ops]), as: UTF8.self))
        _ = try JSONDecoder().decode(OutlinerRowPayload.self, from: Data(encoded.utf8))
        let controller = UIHostingController(rootView: LUISwiftUIRoot(backend: backend, rootID: 1))
        let scene = UIApplication.shared.connectedScenes.compactMap { $0 as? UIWindowScene }.first!
        let window = UIWindow(windowScene: scene)
        window.frame = CGRect(x: 0, y: 0, width: 390, height: 844)
        window.rootViewController = controller
        window.makeKeyAndVisible()
        defer { window.isHidden = true }
        try await Task.sleep(for: .milliseconds(300))
        controller.view.layoutIfNeeded()
        var seen = Set<ObjectIdentifier>()
        var elements: [NSObject] = []
        func collect(_ object: NSObject) {
            guard seen.insert(ObjectIdentifier(object)).inserted else { return }
            elements.append(object)
            if let children = object.accessibilityElements { for case let child as NSObject in children { collect(child) } }
            if let view = object as? UIView { for child in view.subviews { collect(child) } }
        }
        collect(controller.view)
        func element(_ identifier: String) -> NSObject? {
            elements.first { ($0 as? UIView)?.accessibilityIdentifier == identifier }
        }
        let identifiers = elements.compactMap { ($0 as? UIView)?.accessibilityIdentifier }
        print("ROW_ACCESSIBILITY identifiers=\(identifiers)")
        guard let title = element("outliner.block-action.row"),
              let tag = element("button.block-tag.tag"),
              element("button.outliner.collapse.row") != nil,
              element("button.block-task-status") != nil,
              element("outliner.sync-failed.row") != nil else {
            throw NSError(domain: "OutlinerRowCheck", code: 1, userInfo: [NSLocalizedDescriptionKey: "Native row controls must actually render"])
        }
        let disclosure = element("button.outliner.collapse.row") as! UIButton
        precondition(disclosure.bounds.width >= 44 && disclosure.bounds.height >= 44,
                     "Disclosure must have a full 44-point touch target")
        let nearEdge = CGPoint(x: disclosure.bounds.minX + 2, y: disclosure.bounds.maxY - 2)
        let pointInRow = disclosure.convert(nearEdge, to: disclosure.superview)
        precondition(disclosure.superview?.hitTest(pointInRow, with: nil) === disclosure,
                     "Tapping the edge of the disclosure target must not edit the title")
        var missing: [String] = []
        for identifier in ["button.outliner.zoom.row.Visible title", "button.block-task-status"] {
            guard let button = element(identifier) as? UIButton else { fatalError("Missing glyph control") }
            guard let image = button.image(for: .normal) else {
                missing.append("Missing visible glyph: " + identifier)
                continue
            }
            print("ROW_GLYPH id=\(identifier) image_size=\(image.size) image_frame=\(String(describing: button.imageView?.frame))")
            precondition(image.size.width > 0 && button.imageView!.bounds.width > 0,
                         "A glyph must have a visible layout, not only an accessibility identifier")
        }
        if element("outliner.indent-guides.row") == nil {
            missing.append("Missing ancestor guides aligned to parent bullets")
        }
        guard missing.isEmpty else {
            throw NSError(domain: "OutlinerRowCheck", code: 2, userInfo: [NSLocalizedDescriptionKey: missing.joined(separator: "; ")])
        }
        guard let guide = element("outliner.indent-guides.row") as? UIView,
              let shape = guide.layer as? CAShapeLayer, let path = shape.path else {
            fatalError("Ancestor guides must have a rendered path")
        }
        var guidePoints: [CGPoint] = []
        path.applyWithBlock { element in
            if element.pointee.type == .moveToPoint || element.pointee.type == .addLineToPoint {
                guidePoints.append(element.pointee.points[0])
            }
        }
        precondition(guidePoints.count == 6, "Two ancestors and the expanded row must each draw a guide")
        for level in 0..<2 {
            precondition(guidePoints[level * 2] == CGPoint(x: OutlinerLayoutMetrics.bulletCenterX(depth: level), y: 0))
            precondition(guidePoints[level * 2 + 1].y == guide.bounds.height,
                         "Ancestor guides must reach the next virtual row")
        }
        let bullet = element("button.outliner.zoom.row.Visible title") as! UIButton
        let bulletCenter = bullet.convert(CGPoint(x: bullet.bounds.midX, y: bullet.bounds.midY), to: guide)
        precondition(guidePoints[4] == CGPoint(x: bulletCenter.x, y: bulletCenter.y + OutlinerLayoutMetrics.bulletInkRadius),
                     "The expanded parent guide starts below its bullet")
        let gap = tag.accessibilityFrame.minY - title.accessibilityFrame.maxY
        precondition(gap >= 0 && gap <= 4, "Tags must follow their title without an oversized gap")
        var events: [LUIEvent] = []
        backend.onEvent = { events.append($0) }
        if let button = tag as? UIButton { button.sendActions(for: .touchUpInside) }
        precondition(events.contains { if case .extension(_, _, "open-node", let values) = $0 { return values["uuid"] == .string("tag") }; return false })
        let native = elements.compactMap { $0 as? OutlinerTextRowView }.first!
        let statusButton = element("button.block-task-status") as! UIButton
        for (index, icon) in ["backlog", "todo", "doing", "done", "canceled", "review"].enumerated() {
            var updated = payload
            updated["status"] = ["uuid": icon, "title": icon, "icon": "app:task-" + icon]
            updated["collapsed"] = true
            updated["depth"] = index % 2
            let row = try JSONDecoder().decode(OutlinerRowPayload.self, from: JSONSerialization.data(withJSONObject: updated))
            native.update(row, emit: { _, _, _ in })
            native.layoutIfNeeded()
            guide.layoutIfNeeded()
            precondition(statusButton.image(for: .normal) != nil, "Every task status must have a visible glyph")
            precondition(guide.isHidden == (index % 2 == 0), "Reusing a row must clear stale ancestor guides")
        }
        var compactPayload = payload
        compactPayload["status"] = NSNull()
        compactPayload["tags"] = []
        compactPayload["syncFailed"] = false
        compactPayload["depth"] = 0
        compactPayload["hasChildren"] = false
        let leaf = try JSONDecoder().decode(OutlinerRowPayload.self, from: JSONSerialization.data(withJSONObject: compactPayload))
        let fresh = OutlinerTextRowView()
        fresh.update(leaf, emit: { _, _, _ in })
        precondition(!fresh.subviews.contains { $0.accessibilityIdentifier == "button.outliner.collapse.row" },
                     "A leaf must not build a disclosure button")
        native.update(leaf, emit: { _, _, _ in })
        precondition(disclosure.isHidden, "A reused leaf must stop intercepting disclosure taps")
        let leafHeight = native.sizeThatFits(CGSize(width: 390, height: CGFloat.greatestFiniteMagnitude)).height
        compactPayload["hasChildren"] = true
        let parent = try JSONDecoder().decode(OutlinerRowPayload.self, from: JSONSerialization.data(withJSONObject: compactPayload))
        native.update(parent, emit: { _, _, _ in })
        let parentHeight = native.sizeThatFits(CGSize(width: 390, height: CGFloat.greatestFiniteMagnitude)).height
        native.frame = CGRect(x: 0, y: 0, width: 390, height: parentHeight)
        native.layoutIfNeeded()
        let arrow = disclosure.imageView!
        let arrowFrame = arrow.convert(arrow.bounds, to: native)
        print("DISCLOSURE leafHeight=\(leafHeight) parentHeight=\(parentHeight) arrow=\(arrowFrame)")
        precondition(abs(parentHeight - leafHeight) <= 0.1,
                     "The disclosure touch target must not add a blank line between a parent and its child")
        precondition(native.bounds.maxX - arrowFrame.maxX <= 8,
                     "The disclosure glyph must sit near the trailing edge")
        let compactEdge = disclosure.convert(CGPoint(x: 2, y: 42), to: native)
        precondition(native.hitTest(compactEdge, with: nil) === disclosure,
                     "A compact parent must retain the full disclosure touch target")
        compactPayload["trailingInset"] = 12
        compactPayload["collapsed"] = true
        compactPayload["uuid"] = "other"
        let nested = try JSONDecoder().decode(OutlinerRowPayload.self, from: JSONSerialization.data(withJSONObject: compactPayload))
        var tapped = false
        native.update(nested, emit: { action, _, _ in tapped = action == "collapse" })
        native.layoutIfNeeded()
        let nestedArrow = arrow.convert(arrow.bounds, to: native)
        precondition(abs(native.bounds.maxX - nestedArrow.maxX - 12 - OutlinerLayoutMetrics.disclosureGlyphInset) <= 1,
                     "The extra gutter extends the hit target past the arrow")
        precondition(native.hitTest(CGPoint(x: native.bounds.maxX - 1, y: nestedArrow.midY), with: nil) === disclosure)
        precondition(disclosure.accessibilityIdentifier == "button.outliner.collapse.other")
        precondition(disclosure.accessibilityLabel == nested.collapseAccessibilityLabel)
        disclosure.sendActions(for: .touchUpInside)
        precondition(tapped, "Reused disclosure must invoke the current row's action")
        print("PASS: visible bullets, all task glyphs, continuous ancestor guides, compact tags, and row reuse")
    }
}
