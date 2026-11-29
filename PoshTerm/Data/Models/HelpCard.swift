import Foundation
import GRDB

/// Картка довідки для бічної панелі: короткий опис українською і приклади.
/// Таблиця `help_card`; масив `examples` GRDB зберігає як JSON-рядок.
struct HelpCard: Codable, Equatable, Identifiable, Sendable {
    var id: Int64?
    var commandName: String
    var summaryUk: String
    var examples: [String]

    init(id: Int64? = nil, commandName: String, summaryUk: String, examples: [String] = []) {
        self.id = id
        self.commandName = commandName
        self.summaryUk = summaryUk
        self.examples = examples
    }

    enum CodingKeys: String, CodingKey {
        case id, examples
        case commandName = "command_name"
        case summaryUk = "summary_uk"
    }
}

extension HelpCard: FetchableRecord, MutablePersistableRecord {
    static let databaseTableName = "help_card"

    enum Columns {
        static let commandName = Column(CodingKeys.commandName)
    }

    mutating func didInsert(_ inserted: InsertionSuccess) {
        id = inserted.rowID
    }
}
