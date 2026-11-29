import Foundation
import GRDB

/// Шаблон Repository: спільний контракт доступу до даних однієї сутності.
/// UI та Core знають лише цей протокол, а не SQL і не GRDB.
/// (У Swift роль інтерфейсу з посібника виконує `protocol`.)
protocol Repository<Entity>: Sendable {
    associatedtype Entity

    func all() throws -> [Entity]
    func find(id: Int64) throws -> Entity?
    /// INSERT, якщо `id == nil`, інакше UPDATE. Після вставки `entity.id` заповнюється.
    func save(_ entity: inout Entity) throws
    func delete(id: Int64) throws
    func count() throws -> Int
}

/// Спільна реалізація CRUD поверх GRDB для будь-якого запису-таблиці.
/// Конкретному репозиторію досить вказати `dbWriter` — базові операції вже є.
protocol GRDBRepository: Repository
where Entity: FetchableRecord & MutablePersistableRecord & Sendable {
    var dbWriter: any DatabaseWriter { get }
}

extension GRDBRepository {
    func all() throws -> [Entity] {
        try dbWriter.read { db in try Entity.fetchAll(db) }
    }

    func find(id: Int64) throws -> Entity? {
        try dbWriter.read { db in try Entity.fetchOne(db, key: id) }
    }

    func save(_ entity: inout Entity) throws {
        let input = entity
        entity = try dbWriter.write { db in
            var record = input
            try record.save(db)
            return record
        }
    }

    func delete(id: Int64) throws {
        _ = try dbWriter.write { db in try Entity.deleteOne(db, key: id) }
    }

    func count() throws -> Int {
        try dbWriter.read { db in try Entity.fetchCount(db) }
    }
}
