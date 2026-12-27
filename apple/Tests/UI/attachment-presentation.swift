import Foundation
import SwiftUI
import UIKit
import LogseqModel
@testable import Logseq

@main struct CheckAttachmentPresentation {
    @MainActor static func main() async throws {
        precondition(AssetPresentationPolicy.kind(assetType: "video/mp4", localPath: nil) == .video)
        precondition(AssetPresentationPolicy.kind(assetType: "application/octet-stream", localPath: "clip.MOV") == .video)
        let coordinator = LGPlatformPresentationCoordinator()
        var staged: [String] = []
        var placed: [String] = []
        let host = LGPlatformPresentationHost(coordinator: coordinator, confirmOutlinerDelete: {},
            stageAsset: { staged.append($0) }, saveOutlinerAsset: { payload in
                placed.append(payload)
                return true
            })
        var errors: [String] = []
        for old in LGAttachmentService.allCases {
            for next in LGAttachmentService.allCases {
                coordinator.completeAttachment()
                coordinator.presentAttachment(old.rawValue, targetBlockID: "old")
                let binding = old == .camera || old == .photos ? host.mediaPanelBinding : host.presentationBinding(for: old)
                coordinator.presentAttachment(next.rawValue, targetBlockID: "next")
                binding.wrappedValue = false
                if coordinator.attachmentService != next || coordinator.attachmentTargetBlockID != "next" {
                    errors.append("A stale \(old) dismissal cancelled the newer \(next) request")
                }
            }
        }
        coordinator.completeAttachment()
        coordinator.presentAttachment("files", targetBlockID: "live")
        host.presentationBinding(for: .audio).wrappedValue = false
        if coordinator.attachmentService != .files { errors.append("An inactive audio binding cancelled the file picker") }
        let id = coordinator.attachmentRequestID
        if coordinator.presentAttachment("invalid") || coordinator.attachmentRequestID != id { errors.append("An invalid service changed the current request") }
        coordinator.completeAttachment()
        let directory = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        try FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: directory) }
        let longTitle = String(repeating: "界", count: 78) + ".txt"
        let source = directory.appendingPathComponent(longTitle)
        try Data("attachment".utf8).write(to: source)
        coordinator.presentAttachment("files", targetBlockID: "file-target")
        host.importFiles(.success([source]))
        coordinator.presentAttachment("camera", targetBlockID: "camera-target")
        for _ in 0..<100 {
            if !placed.isEmpty { break }
            try await Task.sleep(for: .milliseconds(20))
        }
        try await Task.sleep(for: .milliseconds(20))
        if placed.isEmpty { errors.append("The existing file import was lost") }
        if !staged.isEmpty { errors.append("The editor attachment was sent to Capture") }
        if coordinator.attachmentService != .camera || coordinator.attachmentTargetBlockID != "camera-target" {
            errors.append("Finishing a file import cancelled the newer camera request")
        }
        if let encoded = placed.first {
            let json = try JSONSerialization.jsonObject(with: Data(encoded.utf8)) as! [String: Any]
            if json["targetBlockId"] as? String != "file-target" { errors.append("The imported file moved to a newer request's block") }
            if json["insertAfterTarget"] as? Bool != true { errors.append("The attachment must be placed below its target") }
        }
        coordinator.completeAttachment()
        coordinator.presentAttachment("files")
        host.importFiles(.success([source]))
        for _ in 0..<100 {
            if !staged.isEmpty { break }
            try await Task.sleep(for: .milliseconds(20))
        }
        if let encoded = staged.first {
            let json = try JSONSerialization.jsonObject(with: Data(encoded.utf8)) as! [String: Any]
            if json["title"] as? String != longTitle { errors.append("Capture changed the attachment title") }
            if let path = json["localPath"] as? String, let resolved = LocalAssetPath.resolve(path) {
                if resolved.deletingLastPathComponent().path != LGAssetImporter.draftDirectory.path {
                    errors.append("Capture staged the draft in temporary storage")
                }
                if resolved.lastPathComponent.utf8.count > 64 || resolved.pathExtension != "txt" {
                    errors.append("The stored attachment filename must leave room for the graph import prefix")
                }
                let session = String(decoding: try JSONSerialization.data(withJSONObject: [
                    "graphId": "previous-server-graph", "appPath": ["old-page"],
                    "assets": [["uuid": json["uuid"] as? String ?? "", "localPath": path,
                                "title": longTitle, "payload": encoded]],
                ]), as: UTF8.self)
                try LGUISessionStore.save(session)
                if LGUISessionStore.load() != session { errors.append("The Capture draft could not be restored") }
                try LGUISessionStore.resetGraphNavigation()
                let resetSession = LGUISessionStore.load() ?? ""
                let reset = try JSONSerialization.jsonObject(with: Data(resetSession.utf8)) as? [String: Any]
                let drafts = reset?["assets"] as? [[String: String]]
                if reset?["graphId"] != nil || reset?["appPath"] as? [String] != [] || drafts?.first?["payload"] != encoded {
                    errors.append("Changing servers must reset navigation and preserve the Capture payload")
                }
                let native = LGCoreNativeCaller()
                _ = native.initialize(platformCode: 2, hostCode: 2, authenticationCode: 3)
                defer { _ = native.dispose() }
                _ = native.applyHostUpdate(kind: "restore-ui-session", payload: resetSession)
                _ = native.applyHostUpdate(kind: "save-ui-session", payload: "null")
                let effect = try JSONSerialization.jsonObject(with: Data(native.takeEffect().utf8)) as? [String: Any]
                let persisted = (effect?["effect"] as? [String: Any])?["text"] as? String ?? ""
                let restored = try JSONSerialization.jsonObject(with: Data(persisted.utf8)) as? [String: Any]
                if restored?["assets"] as? [[String: String]] != drafts {
                    errors.append("The core could not restore the attachment after changing servers")
                }
                if try Data(contentsOf: resolved) != Data("attachment".utf8) {
                    errors.append("Changing servers altered the draft attachment file")
                }
                let oldPath = "/var/mobile/Containers/Data/Application/11111111-2222-4333-8444-555555555555/Library/Application Support/CaptureAttachments/" + resolved.lastPathComponent
                func payloadText(_ path: String) throws -> String {
                    var fields = json
                    fields["localPath"] = path
                    return String(decoding: try JSONSerialization.data(withJSONObject: fields), as: UTF8.self)
                }
                func rawSession(_ path: String, _ payload: String) throws -> String {
                    String(decoding: try JSONSerialization.data(withJSONObject: [
                        "destination": "journals", "composerExpanded": true, "unknown": "keep",
                        "assets": [["uuid": json["uuid"] as? String ?? "", "title": longTitle, "localPath": path, "payload": payload]],
                    ]), as: UTF8.self)
                }
                let stale = try rawSession(oldPath, try payloadText(oldPath))
                let sessionFile = FileManager.default.urls(for: .applicationSupportDirectory, in: .userDomainMask)[0].appendingPathComponent("ui-session.json")
                try Data(stale.utf8).write(to: sessionFile, options: .atomic)
                try LGUISessionStore.save(stale + "\n")
                if !FileManager.default.fileExists(atPath: resolved.path) {
                    errors.append("Stale resave deleted the retained file")
                }
                let rebound = LGUISessionStore.load() ?? ""
                let fields = try JSONSerialization.jsonObject(with: Data(rebound.utf8)) as? [String: Any]
                let asset = (fields?["assets"] as? [[String: Any]])?.first
                let moved = (asset?["payload"] as? String).flatMap { try? JSONSerialization.jsonObject(with: Data($0.utf8)) as? [String: Any] }
                if asset?["localPath"] as? String != resolved.path || moved?["localPath"] as? String != resolved.path ||
                    asset?["uuid"] as? String != json["uuid"] as? String || fields?["unknown"] as? String != "keep" ||
                    moved?["uuid"] as? String != json["uuid"] as? String {
                    errors.append("Upgrade restoration did not rebind the attachment and payload consistently")
                }
                let relative = "CaptureAttachments/\(resolved.lastPathComponent)"
                let unrelated = try rawSession(relative, try payloadText(relative))
                try Data(unrelated.utf8).write(to: sessionFile, options: .atomic)
                if LGUISessionStore.load() != unrelated { errors.append("Unrelated attachment path was redirected") }
                try Data(stale.utf8).write(to: sessionFile, options: .atomic)
                try LGUISessionStore.save(#"{"assets":[]}"#)
                if FileManager.default.fileExists(atPath: resolved.path) {
                    errors.append("The removed draft file was retained after upgrade")
                }
            } else {
                errors.append("The staged Capture file is missing")
            }
        } else {
            errors.append("The Capture attachment was not staged")
        }
        guard errors.isEmpty else { throw NSError(domain: "AttachmentPresentationCheck", code: 1, userInfo: [NSLocalizedDescriptionKey: errors.joined(separator: "; ")]) }
        coordinator.completeAttachment()
        let scene = UIApplication.shared.connectedScenes.compactMap { $0 as? UIWindowScene }.first!
        let window = UIWindow(windowScene: scene)
        let controller = UIHostingController(rootView: Text("Attachment presentation check").modifier(host))
        window.rootViewController = controller
        window.makeKeyAndVisible()
        defer { window.isHidden = true }
        try await Task.sleep(for: .milliseconds(300))
        let field = UITextField(frame: CGRect(x: 20, y: 100, width: 250, height: 40))
        field.text = "Capture"
        controller.view.addSubview(field)
        field.becomeFirstResponder()
        for service in ["files", "photos", "audio", "camera", "photos", "audio", "files"] {
            coordinator.presentAttachment(service)
            for _ in 0..<80 {
                if let presented = controller.presentedViewController,
                   !presented.isBeingPresented && !presented.isBeingDismissed { break }
                try await Task.sleep(for: .milliseconds(50))
            }
            guard let presented = controller.presentedViewController else {
                throw NSError(domain: "AttachmentPresentationCheck", code: 2, userInfo: [NSLocalizedDescriptionKey: service + " did not present after keyboard interaction"])
            }
            if service == "files" {
                precondition(presented is UIDocumentPickerViewController, "File must open the system document picker")
            }
            precondition(coordinator.attachmentService?.rawValue == service, "A presentation must retain its own active request")
            print("PICKER_UI service=\(service) controller=\(type(of: presented))")
            coordinator.completeAttachment()
            for _ in 0..<80 {
                if controller.presentedViewController == nil { break }
                try await Task.sleep(for: .milliseconds(50))
            }
            precondition(controller.presentedViewController == nil, "A dismissed picker must allow the next picker to open")
        }
        print("PASS: keyboard-active File/Photo/Audio/Camera presentation and stale picker callbacks")
    }
}
