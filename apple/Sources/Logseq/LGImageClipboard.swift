#if os(iOS)
import UIKit
import ImageIO
import UniformTypeIdentifiers

enum LGImageClipboard {
    private static let listType = "com.logseq.image-list-type"

    struct Image: Sendable {
        let data: Data
        let title: String
        let numbered: Bool?
    }

    @MainActor static func write(_ urls: [URL], replacing changeCount: Int, numbering: [Bool?] = []) async throws {
        guard !urls.isEmpty else { return }
        let items = try await Task.detached(priority: .userInitiated) {
            try urls.map { url in
                let data = try Data(contentsOf: url, options: .mappedIfSafe)
                guard let source = CGImageSourceCreateWithData(data as CFData, nil),
                      CGImageSourceGetCount(source) > 0,
                      let identifier = CGImageSourceGetType(source) as String?,
                      UTType(identifier)?.conforms(to: .image) == true else {
                    throw CocoaError(.fileReadCorruptFile)
                }
                return [identifier: data]
            }
        }.value
        try Task.checkCancellation()
        let pasteboard = UIPasteboard.general
        if pasteboard.changeCount == changeCount {
            pasteboard.items = items.enumerated().map { index, item in
                var representations = item
                if index < numbering.count, let numbered = numbering[index] {
                    representations[listType] = Data([numbered ? 1 : 0])
                }
                return representations
            }
        }
    }

    @MainActor static func images() -> [Image] {
        // Each item may expose several encodings of the same photo. Preserve
        // item order, choosing one original representation per image.
        UIPasteboard.general.items.compactMap { item in
            let numbered = (item[listType] as? Data)?.first.map { $0 == 1 }
            let preferred = [UTType.png.identifier, UTType.jpeg.identifier]
            let types = preferred + item.keys.filter { !preferred.contains($0) }.sorted()
            for type in types where UTType(type)?.conforms(to: .image) == true {
                guard let data = item[type] as? Data,
                      let source = CGImageSourceCreateWithData(data as CFData, nil),
                      CGImageSourceGetCount(source) > 0 else { continue }
                let actualType = CGImageSourceGetType(source).flatMap { UTType($0 as String) }
                return Image(data: data, title: "Pasted image." + (actualType?.preferredFilenameExtension ?? "png"),
                             numbered: numbered)
            }
            if let image = item.values.compactMap({ $0 as? UIImage }).first,
               let data = image.pngData() {
                return Image(data: data, title: "Pasted image.png", numbered: numbered)
            }
            return nil
        }
    }

    static func importImages(_ images: [Image]) async throws -> [LGStagedAssetPayload] {
        var assets: [LGStagedAssetPayload] = []
        do {
            for image in images {
                assets.append(LGStagedAssetPayload(try await LGAssetImporter.persist(data: image.data, title: image.title)))
            }
            return assets
        } catch {
            for asset in assets { try? FileManager.default.removeItem(atPath: asset.localPath) }
            throw error
        }
    }

    static func content(_ assets: [LGStagedAssetPayload], numbering: [Bool?], blockID: String, before: String,
                        selection: NSRange) throws -> String {
        struct Content: Encodable {
            let assets: [LGStagedAssetPayload]
            let numbering: [Bool?]
            let targetBlockId: String
            let beforeTitle: String
            let selectionStart: Int
            let selectionLength: Int
        }
        return String(decoding: try JSONEncoder().encode(Content(assets: assets, numbering: numbering, targetBlockId: blockID, beforeTitle: before,
            selectionStart: selection.location, selectionLength: selection.length)), as: UTF8.self)
    }
}
#endif
