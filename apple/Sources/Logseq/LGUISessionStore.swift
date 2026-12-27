import Foundation

enum LGUISessionStore {
    private static let legacyKey = "logseq.uiSession"

    private static var file: URL {
        URL.applicationSupportDirectory.appendingPathComponent("ui-session.json")
    }

    private static func stored() -> String? {
        (try? String(contentsOf: file, encoding: .utf8)) ?? UserDefaults.standard.string(forKey: legacyKey)
    }

    static func load() -> String? {
        stored().map(normalized)
    }

    static func save(_ session: String) throws {
        let previous = attachmentPaths(load())
        let retained = attachmentPaths(normalized(session))
        let destination = file
        try FileManager.default.createDirectory(at: destination.deletingLastPathComponent(),
                                                withIntermediateDirectories: true)
        try session.write(to: destination, atomically: true, encoding: .utf8)
        UserDefaults.standard.removeObject(forKey: legacyKey)
        deleteDraftFiles(previous.subtracting(retained))
    }

    static func resetGraphNavigation() throws {
        guard let session = load() else { return }
        let fields = (try? JSONSerialization.jsonObject(with: Data(session.utf8))) as? [String: Any]
        let assets = fields?["assets"] as? [[String: Any]] ?? []
        // The core still decodes the navigation fields when no graph is selected.
        let draft = try JSONSerialization.data(withJSONObject: [
            "assets": assets,
            "destination": "journals",
            "composerExpanded": false,
            "searchOpen": false,
            "query": "",
            "appPath": [String](),
            "searchPath": [String](),
            "settingsOpen": false,
        ])
        try save(String(decoding: draft, as: UTF8.self))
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

    private static func normalized(_ session: String) -> String {
        guard session.contains("CaptureAttachments"),
              let data = session.data(using: .utf8),
              let object = try? JSONSerialization.jsonObject(with: data),
              var fields = object as? [String: Any],
              var assets = fields["assets"] as? [[String: Any]] else { return session }
        var changed = false
        for index in assets.indices {
            guard let localPath = assets[index]["localPath"] as? String,
                  let payload = assets[index]["payload"] as? String,
                  let currentPath = reboundPath(localPath),
                  let updatedPayload = reboundPayload(payload, from: localPath, to: currentPath) else { continue }
            assets[index]["localPath"] = currentPath
            assets[index]["payload"] = updatedPayload
            changed = true
        }
        guard changed else { return session }
        fields["assets"] = assets
        guard let updatedData = try? JSONSerialization.data(withJSONObject: fields, options: [.sortedKeys]),
              let updatedSession = String(data: updatedData, encoding: .utf8) else { return session }
        return updatedSession
    }

    private static func reboundPayload(_ payload: String, from oldPath: String, to newPath: String) -> String? {
        guard let data = payload.data(using: .utf8),
              let object = try? JSONSerialization.jsonObject(with: data),
              var fields = object as? [String: Any],
              let payloadPath = fields["localPath"] as? String,
              payloadPath == oldPath else { return nil }
        fields["localPath"] = newPath
        guard let updated = try? JSONSerialization.data(withJSONObject: fields, options: [.sortedKeys]) else { return nil }
        return String(data: updated, encoding: .utf8)
    }

    private static func reboundPath(_ path: String, fileManager: FileManager = .default) -> String? {
        let directory = LGAssetImporter.draftDirectory.standardizedFileURL.path
        guard path.hasPrefix("/"), !path.hasPrefix(directory + "/") else { return nil }
        let parts = path.split(separator: "/", omittingEmptySubsequences: false).dropFirst()
        let suffix = Array(parts.suffix(8))
        guard suffix.count == 8,
              parts.allSatisfy({ !$0.isEmpty && $0 != "." && $0 != ".." }),
              suffix[0] == "Containers", suffix[1] == "Data", suffix[2] == "Application",
              suffix[4] == "Library", suffix[5] == "Application Support",
              suffix[6] == "CaptureAttachments",
              let uuid = UUID(uuidString: String(suffix[3])),
              uuid.uuidString.caseInsensitiveCompare(String(suffix[3])) == .orderedSame,
              isDraftFile(String(suffix[7])),
              !fileManager.fileExists(atPath: path) else { return nil }
        let current = URL(fileURLWithPath: directory).appendingPathComponent(String(suffix[7]))
        var isDirectory: ObjCBool = false
        guard fileManager.fileExists(atPath: current.path, isDirectory: &isDirectory),
              !isDirectory.boolValue else { return nil }
        return current.path
    }

    private static func isDraftFile(_ filename: String) -> Bool {
        let parts = filename.split(separator: ".", omittingEmptySubsequences: false)
        guard parts.count == 1 || parts.count == 2 else { return false }
        let base = String(parts[0])
        guard let uuid = UUID(uuidString: base),
              uuid.uuidString.caseInsensitiveCompare(base) == .orderedSame else { return false }
        if parts.count == 2 {
            let ext = parts[1]
            guard (1...16).contains(ext.count),
                  ext.allSatisfy({ $0.isASCII && ($0.isLetter || $0.isNumber) }) else { return false }
        }
        return true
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
