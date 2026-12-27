import UIKit
import UniformTypeIdentifiers
import ImageIO
import CryptoKit

@main struct SharedProviderCaptureCheck {
    static func main() {
        UIApplicationMain(CommandLine.argc, CommandLine.unsafeArgv, nil,
                          NSStringFromClass(SharedProviderCaptureDelegate.self))
    }
}

@MainActor final class SharedProviderCaptureDelegate: UIResponder, UIApplicationDelegate {
    var window: UIWindow?

    func application(_ application: UIApplication,
                     didFinishLaunchingWithOptions options: [UIApplication.LaunchOptionsKey: Any]? = nil) -> Bool {
        let window = UIWindow(frame: UIScreen.main.bounds)
        window.rootViewController = UIViewController()
        window.makeKeyAndVisible()
        self.window = window
        Task { @MainActor in
            let result: String
            do { try await run(); result = "PASS: text, photos, screenshots, PDF and Markdown survive provider loading, queueing and import" }
            catch { result = "FAIL: \(error)" }
            let output = URL.documentsDirectory.appendingPathComponent("result.txt")
            try? result.write(to: output, atomically: true, encoding: .utf8)
        }
        return true
    }

    func run() async throws {
        let text = NSItemProvider(object: "Shared selected text 中文" as NSString)
        guard case .text("Shared selected text 中文") = await load(text) else {
            throw CheckError.failed("selected text did not load")
        }
        let textItem = SharedItem.text("Shared selected text 中文")
        guard ShareViewController.persist([textItem]) else { throw CheckError.failed("text queue write failed") }
        let inbox = SharedCaptureInbox(directory: SharedCaptureStorage.queueDirectory)
        guard inbox.pendingItems().first(where: { $0.id == textItem.id })?.captureText == "Shared selected text 中文" else {
            throw CheckError.failed("selected text was not persisted")
        }
        inbox.acknowledge(id: textItem.id)
        let alpha = "ALPHA-FIRST-TEXT-11a1: first distinct plain text."
        let bravo = "BRAVO-SECOND-TEXT-22b2: second distinct plain text."
        let accumulator = CaptureAccumulator(providerCount: 2)
        accumulator.record(.text(bravo), routes: [.text], at: 1)
        accumulator.record(.text(alpha), routes: [.text], at: 0)
        let multiple = accumulator.captures(title: "Shared title")
        guard multiple.count == 2,
              multiple.map({ $0.capturePayload?.text }) == [alpha, bravo],
              multiple.map({ $0.capturePayload?.title }) == ["Shared title", nil],
              multiple.allSatisfy({ $0.kind == .payload && $0.capturePayload?.url == nil }),
              Set(multiple.map({ $0.id })).count == 2 else {
            throw CheckError.failed("multiple plain texts were lost, reordered or duplicated: \(multiple)")
        }
        guard ShareViewController.persist(multiple) else {
            throw CheckError.failed("multiple text queue write failed")
        }
        let multiInbox = SharedCaptureInbox(directory: SharedCaptureStorage.queueDirectory)
        let queuedTexts = multiInbox.pendingItems().compactMap { $0.capturePayload?.text }
        guard queuedTexts.filter({ $0 == alpha }).count == 1,
              queuedTexts.filter({ $0 == bravo }).count == 1 else {
            throw CheckError.failed("multiple persisted plain texts were not preserved exactly once")
        }
        for item in multiple { multiInbox.acknowledge(id: item.id) }
        try checkPartialFailurePolicy(alpha: alpha)
        try await checkFailedLoadStagingCleanup()
        let associated = CaptureAccumulator(providerCount: 2)
        associated.record(.url("https://example.com/shared"), routes: [.url], at: 1)
        associated.record(.text("Selected body"), routes: [.text], at: 0)
        let associatedCaptures = associated.captures(title: "Shared title")
        guard associatedCaptures.count == 1,
              let associatedPayload = associatedCaptures.first?.capturePayload,
              associatedPayload.text == "Selected body",
              associatedPayload.title == "Shared title",
              associatedPayload.url == "https://example.com/shared" else {
            throw CheckError.failed("single text plus URL/title association changed: \(associatedCaptures)")
        }
        let titleOnly = CaptureAccumulator(providerCount: 0).captures(title: "Only title")
        guard titleOnly.count == 1,
              let titlePayload = titleOnly.first?.capturePayload,
              titlePayload.text == nil, titlePayload.title == "Only title", titlePayload.url == nil else {
            throw CheckError.failed("title-only capture changed: \(titleOnly)")
        }
        let raw = SharedItem(id: UUID().uuidString.lowercased(), kind: .payload,
            captureText: nil, captureAsset: nil,
            capturePayload: SharedPayload(text: "https://example.com", title: "Example", url: nil))
        guard ShareViewController.persist([raw]),
              let queuedRaw = inbox.pendingItems().first(where: { $0.id == raw.id }),
              queuedRaw.kind == .payload,
              queuedRaw.capturePayload?.text == "https://example.com",
              queuedRaw.capturePayload?.title == "Example",
              queuedRaw.captureText == nil else {
            throw CheckError.failed("raw share metadata did not survive the extension queue")
        }
        inbox.acknowledge(id: raw.id)
        let image = UIGraphicsImageRenderer(size: CGSize(width: 8, height: 8)).image { context in
            UIColor.blue.setFill()
            context.fill(CGRect(x: 0, y: 0, width: 8, height: 8))
        }
        let photo = image.jpegData(compressionQuality: 0.8)!
        let screenshot = image.pngData()!
        let root = URL.documentsDirectory.appendingPathComponent(UUID().uuidString, isDirectory: true)
        try FileManager.default.createDirectory(at: root, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: root) }
        for (name, type, data) in [
            ("Photo.jpg", UTType.jpeg, photo),
            ("Screenshot.png", UTType.png, screenshot),
            ("Document.pdf", UTType.pdf, Data("%PDF-1.4\n%%EOF".utf8)),
            ("Notes.md", UTType(filenameExtension: "md")!, Data("# Heading\n中文 **note**".utf8))
        ] {
            for fileRepresentation in [false, true] {
                let provider = NSItemProvider()
                provider.suggestedName = name
                if fileRepresentation {
                    let source = root.appendingPathComponent(name)
                    try data.write(to: source)
                    provider.registerFileRepresentation(forTypeIdentifier: type.identifier,
                        fileOptions: [], visibility: .all) { finish in
                        finish(source, false, nil)
                        return nil
                    }
                } else {
                    provider.registerDataRepresentation(forTypeIdentifier: type.identifier, visibility: .all) { finish in
                        finish(data, nil)
                        return nil
                    }
                }
                guard case .asset(let item) = await load(provider), let asset = item.captureAsset else {
                    throw CheckError.failed("\(name) did not load from \(fileRepresentation ? "file" : "data")")
                }
                guard ShareViewController.persist([item]) else { throw CheckError.failed("queue write failed") }
                let inbox = SharedCaptureInbox(directory: SharedCaptureStorage.queueDirectory)
                guard let queued = inbox.pendingItems().first(where: { $0.id == item.id }),
                      let payload = queued.captureAsset else { throw CheckError.failed("queue payload missing") }
                let imported = try SharedCaptureAssetImporter.importAsset(payload,
                    sharedDirectory: SharedCaptureStorage.sharedDirectory, documentsDirectory: root)
                guard imported.title == asset.title, imported.size == data.count,
                      try Data(contentsOf: root.appendingPathComponent(imported.localPath)) == data else {
                    throw CheckError.failed("\(name) changed during import")
                }
                inbox.acknowledge(id: item.id)
                guard !inbox.pendingItems().contains(where: { $0.id == item.id }) else {
                    throw CheckError.failed("capture acknowledgement failed")
                }
            }
        }
        guard case .asset(let screenshotItem) = await load(NSItemProvider(object: image)),
              let screenshotAsset = screenshotItem.captureAsset else {
            throw CheckError.failed("UIImage-only screenshot did not load")
        }
        try FileManager.default.removeItem(at: SharedCaptureStorage.sharedDirectory
            .appendingPathComponent(screenshotAsset.stagedFileName))
        let rotated = UIImage(cgImage: image.cgImage!, scale: 1, orientation: .right)
        guard case .asset(let rotatedItem) = await load(NSItemProvider(object: rotated)),
              let rotatedAsset = rotatedItem.captureAsset else { throw CheckError.failed("rotated UIImage did not load") }
        let rotatedURL = SharedCaptureStorage.sharedDirectory.appendingPathComponent(rotatedAsset.stagedFileName)
        defer { try? FileManager.default.removeItem(at: rotatedURL) }
        let rotatedData = try Data(contentsOf: rotatedURL)
        let source = CGImageSourceCreateWithData(rotatedData as CFData, nil)!
        let orientation = (CGImageSourceCopyPropertiesAtIndex(source, 0, nil) as? [CFString: Any])?[kCGImagePropertyOrientation] as? Int
        // UIImage's provider serializes orientation in its representation.
        guard orientation == 6 else { throw CheckError.failed("UIImage orientation was lost: \(String(describing: orientation))") }
        let largeImage = UIGraphicsImageRenderer(size: CGSize(width: 4032, height: 3024), format: {
            let format = UIGraphicsImageRendererFormat(); format.scale = 1; return format
        }()).image { context in
            for x in stride(from: 0, to: 4032, by: 3) {
                UIColor(hue: CGFloat(x % 101) / 101, saturation: 0.8, brightness: 0.8, alpha: 1).setFill()
                context.fill(CGRect(x: x, y: 0, width: 3, height: 3024))
            }
        }
        let largePhoto = largeImage.jpegData(compressionQuality: 1)!
        for fileRepresentation in [false, true] {
            let provider = NSItemProvider()
            provider.suggestedName = "Large.jpg"
            if fileRepresentation {
                let url = root.appendingPathComponent("Large.jpg")
                try largePhoto.write(to: url)
                provider.registerFileRepresentation(forTypeIdentifier: UTType.jpeg.identifier,
                    fileOptions: [], visibility: .all) { finish in finish(url, false, nil); return nil }
            } else {
                provider.registerDataRepresentation(forTypeIdentifier: UTType.jpeg.identifier, visibility: .all) {
                    finish in finish(largePhoto, nil); return nil
                }
            }
            guard case .asset(let item) = await load(provider), let asset = item.captureAsset else {
                throw CheckError.failed("large photo provider failed")
            }
            let staged = SharedCaptureStorage.sharedDirectory.appendingPathComponent(asset.stagedFileName)
            let compressed = try Data(contentsOf: staged)
            guard compressed.count < largePhoto.count * 9 / 10, asset.size == compressed.count,
                  asset.checksum == SHA256.hash(data: compressed).map({ String(format: "%02x", $0) }).joined() else {
                throw CheckError.failed("large photo size/checksum did not reflect compression")
            }
            let imported = try SharedCaptureAssetImporter.importAsset(
                SharedCaptureAsset(title: asset.title, assetType: asset.assetType, size: asset.size,
                    checksum: asset.checksum, stagedFileName: asset.stagedFileName),
                sharedDirectory: SharedCaptureStorage.sharedDirectory, documentsDirectory: root)
            guard imported.size == compressed.count else { throw CheckError.failed("compressed shared photo failed import") }
        }
        let fileURL = root.appendingPathComponent("File URL.md")
        let markdown = Data("# File URL Markdown".utf8)
        try markdown.write(to: fileURL)
        let fileProvider = NSItemProvider()
        fileProvider.registerDataRepresentation(forTypeIdentifier: UTType.fileURL.identifier, visibility: .all) { finish in
            finish(fileURL.dataRepresentation, nil)
            return nil
        }
        guard case .asset(let fileItem) = await load(fileProvider), let asset = fileItem.captureAsset else {
            throw CheckError.failed("file URL was not imported as a document")
        }
        let staged = SharedCaptureStorage.sharedDirectory.appendingPathComponent(asset.stagedFileName)
        guard try Data(contentsOf: staged) == markdown else { throw CheckError.failed("file URL content changed") }
        try FileManager.default.removeItem(at: staged)
    }

    private func checkPartialFailurePolicy(alpha: String) throws {
        let mixed = CaptureAccumulator(providerCount: 2)
        mixed.record(nil, routes: [.asset("com.adobe.pdf"), .fileURL], at: 0)
        mixed.record(.text(alpha), routes: [.text], at: 1)
        guard mixed.hasFailed,
              mixed.captures(title: nil).map({ $0.capturePayload?.text }) == [alpha] else {
            throw CheckError.failed("exhausted file route did not fail a mixed load")
        }
        let fallback = CaptureAccumulator(providerCount: 1)
        fallback.record(.text("FALLBACK"), routes: [.asset("com.adobe.pdf"), .text], at: 0)
        guard !fallback.hasFailed,
              fallback.captures(title: nil).compactMap({ $0.capturePayload?.text }) == ["FALLBACK"] else {
            throw CheckError.failed("successful fallback was counted as failure")
        }
        let unsupported = CaptureAccumulator(providerCount: 1)
        unsupported.record(nil, routes: [], at: 0)
        guard !unsupported.hasFailed, unsupported.captures(title: nil).isEmpty else {
            throw CheckError.failed("unsupported provider changed failure or capture behavior")
        }
        for routes: [ShareCaptureRoute] in [[.text], [.url], [.url, .text]] {
            let optional = CaptureAccumulator(providerCount: 1)
            optional.record(nil, routes: routes, at: 0)
            guard !optional.hasFailed, optional.captures(title: nil).isEmpty else {
                throw CheckError.failed("optional text/URL exhaustion became failure: \(routes)")
            }
        }
    }

    private func checkFailedLoadStagingCleanup() async throws {
        let sharedDirectory = SharedCaptureStorage.sharedDirectory
        try FileManager.default.createDirectory(at: sharedDirectory, withIntermediateDirectories: true)
        let priorName = "\(UUID().uuidString.lowercased())-prior.pdf"
        let priorURL = sharedDirectory.appendingPathComponent(priorName)
        let priorData = Data("%PDF-1.4 prior".utf8)
        try priorData.write(to: priorURL)
        let priorChecksum = SHA256.hash(data: priorData).map { String(format: "%02x", $0) }.joined()
        let priorItem = SharedItem.asset(SharedAsset(title: "prior.pdf", assetType: "application/pdf",
            size: priorData.count, checksum: priorChecksum, stagedFileName: priorName))
        guard ShareViewController.persist([priorItem]) else {
            throw CheckError.failed("prior queued fixture write failed")
        }
        let inbox = SharedCaptureInbox(directory: SharedCaptureStorage.queueDirectory)
        defer {
            inbox.acknowledge(id: priorItem.id)
            try? FileManager.default.removeItem(at: priorURL)
        }
        let provider = NSItemProvider()
        provider.suggestedName = "New.pdf"
        provider.registerDataRepresentation(forTypeIdentifier: UTType.pdf.identifier, visibility: .all) { finish in
            finish(Data("%PDF-1.4 new".utf8), nil)
            return nil
        }
        guard case .asset(let newItem) = await load(provider), let newAsset = newItem.captureAsset else {
            throw CheckError.failed("failed-load staging fixture did not load")
        }
        let stagedURL = sharedDirectory.appendingPathComponent(newAsset.stagedFileName)
        defer { try? FileManager.default.removeItem(at: stagedURL) }
        guard FileManager.default.fileExists(atPath: stagedURL.path) else {
            throw CheckError.failed("failed-load fixture did not stage a file")
        }
        let accumulator = CaptureAccumulator(providerCount: 2)
        accumulator.record(.asset(newItem), routes: [.asset("com.adobe.pdf")], at: 0)
        accumulator.record(nil,
            routes: ShareCaptureRoutePolicy.routes(for: ["com.adobe.pdf", "public.file-url"]), at: 1)
        guard accumulator.hasFailed else { throw CheckError.failed("staged mixed load did not fail") }
        accumulator.discardStagedFiles()
        guard !FileManager.default.fileExists(atPath: stagedURL.path),
              FileManager.default.fileExists(atPath: priorURL.path),
              inbox.pendingItems().contains(where: { $0.id == priorItem.id }) else {
            throw CheckError.failed("failed load cleanup touched prior queued state or kept staged file")
        }
    }

    private func load(_ provider: NSItemProvider) async -> LoadedProviderCapture? {
        await withCheckedContinuation { continuation in
            ShareCaptureRouteRunner.firstResult(
                in: ShareCaptureRoutePolicy.routes(for: provider.registeredTypeIdentifiers)
            ) { route, finish in
                ShareViewController.load(route, from: provider, completion: finish)
            } completion: { continuation.resume(returning: $0) }
        }
    }

    enum CheckError: Error { case failed(String) }
}
