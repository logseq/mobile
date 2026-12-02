import Foundation

enum LGUISessionStore {
    private static let legacyKey = "logseq.uiSession"

    private static var file: URL {
        URL.applicationSupportDirectory.appendingPathComponent("ui-session.json")
    }

    static func load() -> String? {
        (try? String(contentsOf: file, encoding: .utf8)) ?? UserDefaults.standard.string(forKey: legacyKey)
    }

    static func save(_ session: String) throws {
        let previous = attachmentPaths(load())
        let retained = attachmentPaths(session)
        let destination = file
        try FileManager.default.createDirectory(at: destination.deletingLastPathComponent(),
                                                withIntermediateDirectories: true)
        try session.write(to: destination, atomically: true, encoding: .utf8)
        UserDefaults.standard.removeObject(forKey: legacyKey)
        deleteDraftFiles(previous.subtracting(retained))
    }

    static func clear() {
        let paths = attachmentPaths(load())
        UserDefaults.standard.removeObject(forKey: legacyKey)
        let destination = file
        if FileManager.default.fileExists(atPath: destination.path) {
            guard (try? FileManager.default.removeItem(at: destination)) != nil else { return }
        }
        deleteDraftFiles(paths)
    }

    private struct Session: Decodable {
        struct Attachment: Decodable {
            let localPath: String
        }
        let assets: [Attachment]
    }

    private static func attachmentPaths(_ session: String?) -> Set<String> {
        guard let session, let decoded = try? JSONDecoder().decode(Session.self, from: Data(session.utf8)) else {
            return []
        }
        return Set(decoded.assets.map(\.localPath))
    }

    private static func deleteDraftFiles(_ paths: Set<String>) {
        let directory = LGAssetImporter.draftDirectory.standardizedFileURL.path
        for path in paths where path.hasPrefix("/") {
            let file = URL(fileURLWithPath: path).standardizedFileURL
            if file.deletingLastPathComponent().path == directory {
                try? FileManager.default.removeItem(at: file)
            }
        }
    }
}
