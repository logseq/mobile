import Foundation
#if !os(Android)
import OSLog
#endif

public enum LogseqRuntimeLogLevel: String, Codable, Hashable, Sendable {
    case debug
    case info
    case error
}

public enum LogseqRuntimeLogSource: String, Codable, Hashable, Sendable {
    case ui
    case core
}

public struct LogseqRuntimeLogRecord: Identifiable, Codable, Hashable, Sendable {
    public let id: Int
    public let timestampMilliseconds: Int
    public let level: LogseqRuntimeLogLevel
    public let source: LogseqRuntimeLogSource
    public let message: String
}

public final class LogseqRuntimeLog: @unchecked Sendable {
    public static let shared: LogseqRuntimeLog = {
        let directory = FileManager.default.urls(for: .applicationSupportDirectory, in: .userDomainMask).first?
            .appendingPathComponent("Logseq")
        return LogseqRuntimeLog(
            persistenceURL: directory?.appendingPathComponent("last-error.json"),
            backgroundSyncURL: directory?.appendingPathComponent("background-sync.jsonl"),
            onError: { message in Task { @MainActor in LogseqErrorFeedback.shared.receive(message) } }
        )
    }()

    private static let backgroundSyncByteLimit = 1_048_576
    private let onError: (@Sendable (String) -> Void)?
    private var lastErrorRecord: LogseqRuntimeLogRecord?
    public var lastError: LogseqRuntimeLogRecord? { lock.withLock { lastErrorRecord } }
    private let persistenceURL: URL?
    private let backgroundSyncURL: URL?
    private let capacity: Int
    private let lock = NSLock()
    private var nextID = 0
    private var storage: [LogseqRuntimeLogRecord] = []
    private var backgroundSyncHistory: [LogseqRuntimeLogRecord] = []

    public init(
        capacity: Int = 500,
        persistenceURL: URL? = nil,
        backgroundSyncURL: URL? = nil,
        onError: (@Sendable (String) -> Void)? = nil
    ) {
        self.persistenceURL = persistenceURL
        self.backgroundSyncURL = backgroundSyncURL
        self.onError = onError
        self.capacity = max(1, capacity)
        if let persistenceURL, let data = try? Data(contentsOf: persistenceURL),
           let record = try? JSONDecoder().decode(LogseqRuntimeLogRecord.self, from: data) {
            lastErrorRecord = record
            nextID = record.id
        }
        if let backgroundSyncURL, let data = try? Data(contentsOf: backgroundSyncURL) {
            backgroundSyncHistory = Self.decodeBackgroundSyncHistory(data)
            nextID = max(nextID, backgroundSyncHistory.last?.id ?? 0)
        }
    }

    public func append(
        level: LogseqRuntimeLogLevel,
        source: LogseqRuntimeLogSource,
        message: String,
        timestampMilliseconds: Int = Int(Date().timeIntervalSince1970 * 1_000),
        persistForBackgroundSync: Bool = false
    ) {
        lock.lock()
        nextID += 1
        let record = LogseqRuntimeLogRecord(
            id: nextID,
            timestampMilliseconds: timestampMilliseconds,
            level: level,
            source: source,
            message: message
        )
        if persistForBackgroundSync, saveBackgroundSyncRecord(record) {
            backgroundSyncHistory.append(record)
        } else {
            storage.append(record)
            if storage.count > capacity { storage.removeFirst() }
        }
        if level == .error {
            lastErrorRecord = record
            if let persistenceURL, let data = try? JSONEncoder().encode(lastErrorRecord) {
                try? FileManager.default.createDirectory(at: persistenceURL.deletingLastPathComponent(), withIntermediateDirectories: true)
                try? data.write(to: persistenceURL, options: .atomic)
            }
        }
        lock.unlock()
        if level == .error { onError?(message) }
    }

    private static func decodeBackgroundSyncHistory(_ data: Data) -> [LogseqRuntimeLogRecord] {
        let decoder = JSONDecoder()
        return data.split(separator: 0x0A).compactMap {
            try? decoder.decode(LogseqRuntimeLogRecord.self, from: Data($0))
        }
    }

    private func saveBackgroundSyncRecord(_ record: LogseqRuntimeLogRecord) -> Bool {
        guard let url = backgroundSyncURL else { return false }
        let manager = FileManager.default
        let limit = Self.backgroundSyncByteLimit
        do {
            // Start with a separator so an interrupted append cannot hide the next entry.
            var line = Data([0x0A])
            line.append(try JSONEncoder().encode(record))
            guard line.count <= limit else { return false }
            if !manager.fileExists(atPath: url.path) {
                try manager.createDirectory(at: url.deletingLastPathComponent(), withIntermediateDirectories: true)
                try writeBackgroundSyncHistory(line, to: url)
            } else {
                let file = try FileHandle(forWritingTo: url)
                defer { try? file.close() }
                let offset = try file.seekToEnd()
                if offset + UInt64(line.count) <= UInt64(limit) {
                    try file.write(contentsOf: line)
                } else {
                    let recent = try Data(contentsOf: url).suffix(min(limit / 2, limit - line.count))
                    let retained = recent.firstIndex(of: 0x0A).map { Data(recent[$0...]) } ?? Data()
                    try writeBackgroundSyncHistory(retained + line, to: url)
                    backgroundSyncHistory = Self.decodeBackgroundSyncHistory(retained)
                }
            }
            return true
        } catch {
            #if !os(Android)
            Logger(subsystem: "com.logseq.logseq", category: "Logseq")
                .error("Could not save background sync history: code=\((error as NSError).code)")
            #endif
            return false
        }
    }

    private func writeBackgroundSyncHistory(_ data: Data, to url: URL) throws {
        #if os(iOS)
        try data.write(to: url, options: [.atomic, .completeFileProtectionUntilFirstUserAuthentication])
        #else
        try data.write(to: url, options: .atomic)
        #endif
    }

    public func records(
        source: LogseqRuntimeLogSource? = nil,
        errorsOnly: Bool = false,
        newestFirst: Bool = false
    ) -> [LogseqRuntimeLogRecord] {
        let (ordinary, backgroundSync) = lock.withLock { (storage, backgroundSyncHistory) }
        func matches(_ record: LogseqRuntimeLogRecord) -> Bool {
            (source == nil || record.source == source)
                && (!errorsOnly || record.level == .error)
        }
        let filtered = ordinary.filter(matches) + backgroundSync.filter(matches).suffix(500)
        return filtered.sorted { newestFirst ? $0.id > $1.id : $0.id < $1.id }
    }

    public func exportText() -> String {
        let snapshot = lock.withLock {
            var records = storage + backgroundSyncHistory
            if let lastErrorRecord, !records.contains(where: { $0.id == lastErrorRecord.id }) {
                records.append(lastErrorRecord)
            }
            return records
        }
        let format = Date.ISO8601FormatStyle(includingFractionalSeconds: true)
        return snapshot.sorted { $0.id < $1.id }.map { record in
            let date = Date(timeIntervalSince1970: Double(record.timestampMilliseconds) / 1_000)
            let timestamp = date.ISO8601Format(format)
            return "\(timestamp) \(record.level.rawValue.uppercased()) \(record.source.rawValue) \(record.message)"
        }.joined(separator: "\n")
    }
}
