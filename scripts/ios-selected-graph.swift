import Foundation
import SQLite3

@main
enum SelectedGraphCheckpoint {
    private static func fail(_ message: String) -> Never {
        FileHandle.standardError.write(Data("error: \(message)\n".utf8))
        exit(1)
    }

    static func main() {
        let arguments = CommandLine.arguments
        guard arguments.count == 4 else { fail("usage: ios-selected-graph <databasePath> <graphID> <graphName>") }
        let databasePath = arguments[1], graphID = arguments[2]
        guard !graphID.isEmpty else { fail("selected graph ID is empty") }
        let directory = LogseqGraphLocalStorage.directoryURL(
            databasePath: databasePath, graphID: graphID, graphName: arguments[3])
        let graphDatabase = directory.appendingPathComponent("graph.sqlite")
        var isDirectory: ObjCBool = false
        guard FileManager.default.fileExists(atPath: graphDatabase.path, isDirectory: &isDirectory),
              !isDirectory.boolValue else { fail("selected graph database is missing") }
        var connection: OpaquePointer?
        guard sqlite3_open_v2(graphDatabase.path, &connection, SQLITE_OPEN_READONLY, nil) == SQLITE_OK,
              let connection else {
            if let connection { sqlite3_close(connection) }
            fail("selected graph database cannot be opened read-only")
        }
        defer { sqlite3_close(connection) }
        var statement: OpaquePointer?
        let query = "SELECT graph_id, applied_server_t FROM sync_meta WHERE singleton = 1 LIMIT 1"
        guard sqlite3_prepare_v2(connection, query, -1, &statement, nil) == SQLITE_OK,
              let statement else { fail("selected graph checkpoint is missing graph_id") }
        defer { sqlite3_finalize(statement) }
        guard sqlite3_step(statement) == SQLITE_ROW else { fail("selected graph has no sync checkpoint row") }
        guard sqlite3_column_type(statement, 0) == SQLITE_TEXT,
              let stored = sqlite3_column_text(statement, 0),
              String(cString: stored) == graphID else { fail("selected graph checkpoint graph_id mismatch") }
        guard sqlite3_column_type(statement, 1) != SQLITE_NULL,
              let cursorText = sqlite3_column_text(statement, 1) else {
            fail("selected graph checkpoint cursor is missing")
        }
        let cursor = String(cString: cursorText)
        guard !cursor.isEmpty, cursor.utf8.allSatisfy({ $0 >= 48 && $0 <= 57 }) else {
            fail("selected graph checkpoint cursor is not numeric")
        }
        print(cursor)
    }
}
