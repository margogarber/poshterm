import Foundation
import GRDB

/// Звідки з'явилась команда в рядку вводу.
enum CommandSource: String, Codable, Sendable, DatabaseValueConvertible {
    case typed      // користувач ввів сам
    case ai         // запропонував AI-помічник
    case history    // повтор з історії
}

/// Запис історії команд, спільної для всіх вкладок. Таблиця `history_entry`.
struct HistoryEntry: Codable, Equatable, Identifiable, Sendable {
    var id: Int64?
    var command: String
    var workingDirectory: String
    var exitCode: Int?          // nil — команда ще виконується або перервана
    var startedAt: Date
    var durationMs: Int?
    var source: CommandSource

    init(id: Int64? = nil,
         command: String,
         workingDirectory: String,
         exitCode: Int? = nil,
         startedAt: Date = Date(),
         durationMs: Int? = nil,
         source: CommandSource = .typed) {
        self.id = id
        self.command = command
        self.workingDirectory = workingDirectory
        self.exitCode = exitCode
        self.startedAt = startedAt
        self.durationMs = durationMs
        self.source = source
    }

    var succeeded: Bool { exitCode == 0 }

    enum CodingKeys: String, CodingKey {
        case id, command, source
        case workingDirectory = "working_directory"
        case exitCode = "exit_code"
        case startedAt = "started_at"
        case durationMs = "duration_ms"
    }
}

extension HistoryEntry: FetchableRecord, MutablePersistableRecord {
    static let databaseTableName = "history_entry"

    enum Columns {
        static let command = Column(CodingKeys.command)
        static let startedAt = Column(CodingKeys.startedAt)
        static let workingDirectory = Column(CodingKeys.workingDirectory)
        static let exitCode = Column(CodingKeys.exitCode)
    }

    mutating func didInsert(_ inserted: InsertionSuccess) {
        id = inserted.rowID
    }
}
