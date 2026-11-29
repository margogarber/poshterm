import Foundation
import GRDB

/// Картки довідки для бічної панелі.
protocol HelpCardRepository: Repository where Entity == HelpCard {
    /// Картка для команди під курсором; регістр не важливий (COLLATE NOCASE).
    func card(for commandName: String) throws -> HelpCard?
}

final class SQLiteHelpCardRepository: GRDBRepository, HelpCardRepository {
    let dbWriter: any DatabaseWriter

    init(_ database: AppDatabase) {
        self.dbWriter = database.dbWriter
    }

    func card(for commandName: String) throws -> HelpCard? {
        try dbWriter.read { db in
            try HelpCard
                .filter(HelpCard.Columns.commandName == commandName)
                .fetchOne(db)
        }
    }
}
