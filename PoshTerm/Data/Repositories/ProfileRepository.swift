import Foundation
import GRDB

/// Профілі оформлення та їхні кольори синтаксису.
protocol ProfileRepository: Repository where Entity == Profile {
    /// Профіль, позначений як основний (є завжди після міграції v1_seed).
    func defaultProfile() throws -> Profile
    /// Робить профіль основним; знімає позначку з усіх інших в одній транзакції.
    func setDefault(id: Int64) throws
    func colors(forProfile profileId: Int64) throws -> [TokenColor]
    /// Зберігає колір токена; пара (profile_id, token_kind) унікальна — існуючий запис оновлюється.
    func saveColor(_ color: inout TokenColor) throws
}

enum RepositoryError: Error, Equatable {
    case notFound(String)
}

final class SQLiteProfileRepository: GRDBRepository, ProfileRepository {
    let dbWriter: any DatabaseWriter

    init(_ database: AppDatabase) {
        self.dbWriter = database.dbWriter
    }

    func defaultProfile() throws -> Profile {
        let profile = try dbWriter.read { db in
            try Profile.filter(Profile.Columns.isDefault == true).fetchOne(db)
        }
        guard let profile else { throw RepositoryError.notFound("default profile") }
        return profile
    }

    func setDefault(id: Int64) throws {
        try dbWriter.write { db in
            guard try Profile.exists(db, key: id) else {
                throw RepositoryError.notFound("profile \(id)")
            }
            try Profile.updateAll(db, Profile.Columns.isDefault.set(to: false))
            try Profile.filter(key: id).updateAll(db, Profile.Columns.isDefault.set(to: true))
        }
    }

    func colors(forProfile profileId: Int64) throws -> [TokenColor] {
        try dbWriter.read { db in
            try TokenColor
                .filter(TokenColor.Columns.profileId == profileId)
                .order(TokenColor.Columns.tokenKind)
                .fetchAll(db)
        }
    }

    func saveColor(_ color: inout TokenColor) throws {
        let input = color
        color = try dbWriter.write { db in
            var record = input
            if record.id == nil,
               let existing = try TokenColor
                   .filter(TokenColor.Columns.profileId == record.profileId)
                   .filter(TokenColor.Columns.tokenKind == record.tokenKind)
                   .fetchOne(db) {
                record.id = existing.id
            }
            try record.save(db)
            return record
        }
    }
}
