import Foundation
import GRDB

/// Курсова: фільтри історії, як в Atuin — текст, лише ця папка, лише успішні.
struct HistoryQuery: Equatable {
    var text = ""
    /// `nil` — усі папки.
    var directory: String?
    var onlySuccessful = false
}

/// Історія команд: спільна для всіх вкладок, з пошуком.
protocol HistoryRepository: Repository where Entity == HistoryEntry {
    /// Пошук із фільтрами (курсова), новіші першими.
    func search(_ query: HistoryQuery, limit: Int) throws -> [HistoryEntry]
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

    /// SELECT … WHERE command LIKE ? [AND working_directory = ?] [AND exit_code = 0] ORDER BY started_at DESC.
    func search(_ query: HistoryQuery, limit: Int = 300) throws -> [HistoryEntry] {
        try dbWriter.read { db in
            var request = HistoryEntry.all()
            let text = query.text.trimmingCharacters(in: .whitespaces)
            if !text.isEmpty { request = request.filter(HistoryEntry.Columns.command.like("%\(text)%")) }
            if let directory = query.directory { request = request.filter(HistoryEntry.Columns.workingDirectory == directory) }
            if query.onlySuccessful { request = request.filter(HistoryEntry.Columns.exitCode == 0) }
            return try request.order(HistoryEntry.Columns.startedAt.desc).limit(limit).fetchAll(db)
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
