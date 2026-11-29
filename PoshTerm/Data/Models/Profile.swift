import Foundation
import GRDB

/// Профіль оформлення терміналу: шрифт, фон, прозорість і розмір вікна.
/// Таблиця `profile`. Кольори синтаксису зберігаються окремо в `token_color` (1 → *).
struct Profile: Codable, Equatable, Identifiable, Sendable {
    var id: Int64?
    var name: String
    var fontName: String
    var fontSize: Double
    var backgroundHex: String
    var opacity: Double
    var columns: Int
    var rows: Int
    var isDefault: Bool

    init(id: Int64? = nil,
         name: String,
         fontName: String = "SF Mono",
         fontSize: Double = 13,
         backgroundHex: String = "#1E1E1E",
         opacity: Double = 1.0,
         columns: Int = 120,
         rows: Int = 32,
         isDefault: Bool = false) {
        self.id = id
        self.name = name
        self.fontName = fontName
        self.fontSize = fontSize
        self.backgroundHex = backgroundHex
        self.opacity = opacity
        self.columns = columns
        self.rows = rows
        self.isDefault = isDefault
    }

    enum CodingKeys: String, CodingKey {
        case id, name, opacity, columns, rows
        case fontName = "font_name"
        case fontSize = "font_size"
        case backgroundHex = "background_hex"
        case isDefault = "is_default"
    }
}

// MARK: - Відображення на таблицю (GRDB)

extension Profile: FetchableRecord, MutablePersistableRecord {
    static let databaseTableName = "profile"

    enum Columns {
        static let name = Column(CodingKeys.name)
        static let isDefault = Column(CodingKeys.isDefault)
    }

    /// Після INSERT отримуємо згенерований SQLite id.
    mutating func didInsert(_ inserted: InsertionSuccess) {
        id = inserted.rowID
    }
}
