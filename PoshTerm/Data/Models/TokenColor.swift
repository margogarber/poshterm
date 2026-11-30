import Foundation
import GRDB

/// Тип синтаксичної конструкції PowerShell, для якої задається колір.
enum TokenKind: String, Codable, CaseIterable, Sendable {
    case cmdlet, parameter, string, variable, number, comment, `operator`, keyword

    /// Назва для вкладки «Кольори» у налаштуваннях.
    var title: String {
        switch self {
        case .cmdlet:    return L("Командлет")
        case .parameter: return L("Параметр")
        case .string:    return L("Рядок")
        case .variable:  return L("Змінна")
        case .number:    return L("Число")
        case .comment:   return L("Коментар")
        case .operator:  return L("Оператор")
        case .keyword:   return L("Ключове слово")
        }
    }
}

extension TokenKind: DatabaseValueConvertible {}

/// Колір одного типу токена в межах профілю. Таблиця `token_color`.
struct TokenColor: Codable, Equatable, Identifiable, Sendable {
    var id: Int64?
    var profileId: Int64
    var tokenKind: TokenKind
    var hex: String
    var isBold: Bool

    init(id: Int64? = nil, profileId: Int64, tokenKind: TokenKind, hex: String, isBold: Bool = false) {
        self.id = id
        self.profileId = profileId
        self.tokenKind = tokenKind
        self.hex = hex
        self.isBold = isBold
    }

    enum CodingKeys: String, CodingKey {
        case id, hex
        case profileId = "profile_id"
        case tokenKind = "token_kind"
        case isBold = "is_bold"
    }
}

extension TokenColor: FetchableRecord, MutablePersistableRecord {
    static let databaseTableName = "token_color"

    enum Columns {
        static let profileId = Column(CodingKeys.profileId)
        static let tokenKind = Column(CodingKeys.tokenKind)
    }

    mutating func didInsert(_ inserted: InsertionSuccess) {
        id = inserted.rowID
    }
}
