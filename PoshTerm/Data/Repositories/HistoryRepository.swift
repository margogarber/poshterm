import Foundation
import GRDB

/// Історія команд: спільна для всіх вкладок, з пошуком.
protocol HistoryRepository: Repository where Entity == HistoryEntry {
    /// Останні команди, новіші першими — для стрілок ↑↓ у рядку вводу.
    func recent(limit: Int) throws -> [HistoryEntry]
    /// Пошук за підрядком (без урахування регістру), новіші першими.
    func search(text: String, limit: Int) throws -> [HistoryEntry]
    /// Записує результат команди, коли pwsh повідомив код виходу.
    func finish(id: Int64, exitCode: Int, durationMs: Int) throws
    func clear() throws
}

final class SQLiteHistoryRepository: GRDBRepository, HistoryRepository {
    let dbWriter: any DatabaseWriter

    init(_ database: AppDatabase) {
        self.dbWriter = database.dbWriter
    }

    func recent(limit: Int = 100) throws -> [HistoryEntry] {
        try dbWriter.read { db in
            try HistoryEntry
                .order(HistoryEntry.Columns.startedAt.desc)
                .limit(limit)
                .fetchAll(db)
        }
    }

    func search(text: String, limit: Int = 50) throws -> [HistoryEntry] {
        let trimmed = text.trimmingCharacters(in: .whitespaces)
        guard !trimmed.isEmpty else { return try recent(limit: limit) }
        return try dbWriter.read { db in
            try HistoryEntry
                .filter(HistoryEntry.Columns.command.like("%\(trimmed)%"))
                .order(HistoryEntry.Columns.startedAt.desc)
                .limit(limit)
                .fetchAll(db)
        }
    }

    func finish(id: Int64, exitCode: Int, durationMs: Int) throws {
        try dbWriter.write { db in
            guard var entry = try HistoryEntry.fetchOne(db, key: id) else {
                throw RepositoryError.notFound("history entry \(id)")
            }
            entry.exitCode = exitCode
            entry.durationMs = durationMs
            try entry.update(db)
        }
    }

    func clear() throws {
        _ = try dbWriter.write { db in try HistoryEntry.deleteAll(db) }
    }
}
