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
            backgroundSyncURL: directory?.appendingPathComponent("background-sync.json"),
            onError: { message in Task { @MainActor in LogseqErrorFeedback.shared.receive(message) } }
        )
    }()

    private static let backgroundSyncCapacity = 200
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
        if let backgroundSyncURL, let data = try? Data(contentsOf: backgroundSyncURL),
           let records = try? JSONDecoder().decode([LogseqRuntimeLogRecord].self, from: data) {
            backgroundSyncHistory = Array(records.suffix(Self.backgroundSyncCapacity))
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
        if persistForBackgroundSync {
            backgroundSyncHistory.append(record)
            if backgroundSyncHistory.count > Self.backgroundSyncCapacity {
                backgroundSyncHistory.removeFirst()
            }
            saveBackgroundSyncHistory()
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

    private func saveBackgroundSyncHistory() {
        guard let backgroundSyncURL else { return }
        do {
            try FileManager.default.createDirectory(at: backgroundSyncURL.deletingLastPathComponent(), withIntermediateDirectories: true)
            let data = try JSONEncoder().encode(backgroundSyncHistory)
            #if os(iOS)
            try data.write(to: backgroundSyncURL, options: [.atomic, .completeFileProtectionUntilFirstUserAuthentication])
            #else
            try data.write(to: backgroundSyncURL, options: .atomic)
            #endif
        } catch {
            #if !os(Android)
            Logger(subsystem: "com.logseq.logseq", category: "Logseq")
                .error("Could not save background sync history: code=\((error as NSError).code)")
            #endif
        }
    }

    public func records(
        source: LogseqRuntimeLogSource? = nil,
        errorsOnly: Bool = false,
        newestFirst: Bool = false
    ) -> [LogseqRuntimeLogRecord] {
        lock.lock()
        let snapshot = storage + backgroundSyncHistory
        lock.unlock()
        let filtered = snapshot.filter { record in
            (source == nil || record.source == source)
                && (!errorsOnly || record.level == .error)
        }
        return filtered.sorted { newestFirst ? $0.id > $1.id : $0.id < $1.id }
    }

    public func exportText() -> String {
        records().map { record in
            "\(record.timestampMilliseconds) \(record.level.rawValue.uppercased()) \(record.source.rawValue) \(record.message)"
        }.joined(separator: "\n")
    }
}
