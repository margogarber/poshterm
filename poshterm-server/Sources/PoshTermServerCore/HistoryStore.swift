import Foundation
import SQLite3

/// Серверна частина зберігає дані: кожна команда, виконана через сервер, записується в SQLite
/// (окремий файл поруч із БД застосунку). Бібліотека — системна libsqlite3, без залежностей.
public final class HistoryStore {
    private var db: OpaquePointer?
    public let path: String

    public static var defaultPath: String {
        let support = FileManager.default.urls(for: .applicationSupportDirectory, in: .userDomainMask)[0]
            .appendingPathComponent("PoshTerm", isDirectory: true)
        try? FileManager.default.createDirectory(at: support, withIntermediateDirectories: true)
        return support.appendingPathComponent("poshterm-server.sqlite").path
    }

    public init(path: String = HistoryStore.defaultPath) throws {
        self.path = path
        guard sqlite3_open(path, &db) == SQLITE_OK else {
            throw ServerError("cannot open \(path)")
        }
        sqlite3_busy_timeout(db, 2_000)
        try execute("""
            CREATE TABLE IF NOT EXISTS server_history (
              id INTEGER PRIMARY KEY,
              session_id TEXT NOT NULL,
              shell TEXT NOT NULL,
              client INTEGER,
              command TEXT NOT NULL,
              working_directory TEXT,
              exit_code INTEGER,
              started_at TEXT NOT NULL,
              duration_ms INTEGER)
            """)
    }

    deinit { sqlite3_close(db) }

    /// Початок команди; повертає id запису.
    @discardableResult
    public func recordStart(session: UUID, shell: String, client: Int, command: String, directory: String) -> Int64? {
        let sql = """
            INSERT INTO server_history (session_id, shell, client, command, working_directory, started_at)
            VALUES (?, ?, ?, ?, ?, ?)
            """
        let ok = withStatement(sql) { statement in
            bind(statement, 1, session.uuidString)
            bind(statement, 2, shell)
            sqlite3_bind_int64(statement, 3, Int64(client))
            bind(statement, 4, command)
            bind(statement, 5, directory)
            bind(statement, 6, ISO8601DateFormatter().string(from: Date()))
            return sqlite3_step(statement) == SQLITE_DONE
        }
        return ok ? sqlite3_last_insert_rowid(db) : nil
    }

    public func recordFinish(id: Int64, exitCode: Int, durationMs: Int) {
        _ = withStatement("UPDATE server_history SET exit_code = ?, duration_ms = ? WHERE id = ?") { statement in
            sqlite3_bind_int64(statement, 1, Int64(exitCode))
            sqlite3_bind_int64(statement, 2, Int64(durationMs))
            sqlite3_bind_int64(statement, 3, id)
            return sqlite3_step(statement) == SQLITE_DONE
        }
    }

    /// Кількість записів (для журналу і тестів).
    public func count() -> Int {
        var result = 0
        _ = withStatement("SELECT COUNT(*) FROM server_history") { statement in
            if sqlite3_step(statement) == SQLITE_ROW { result = Int(sqlite3_column_int64(statement, 0)) }
            return true
        }
        return result
    }

    // MARK: - SQLite

    private func execute(_ sql: String) throws {
        guard sqlite3_exec(db, sql, nil, nil, nil) == SQLITE_OK else {
            throw ServerError(String(cString: sqlite3_errmsg(db)))
        }
    }

    private func withStatement(_ sql: String, _ body: (OpaquePointer?) -> Bool) -> Bool {
        var statement: OpaquePointer?
        guard sqlite3_prepare_v2(db, sql, -1, &statement, nil) == SQLITE_OK else { return false }
        defer { sqlite3_finalize(statement) }
        return body(statement)
    }

    private static let transient = unsafeBitCast(-1, to: sqlite3_destructor_type.self)

    private func bind(_ statement: OpaquePointer?, _ index: Int32, _ text: String) {
        sqlite3_bind_text(statement, index, text, -1, Self.transient)
    }
}
