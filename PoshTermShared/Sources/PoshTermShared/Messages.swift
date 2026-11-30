import Foundation

// Лабораторна робота 9 — патерн «Клієнт-сервер», загальна частина (middleware).
//
// Тут лише те, про що клієнт і сервер мають домовитися: які повідомлення ходять мережею
// і як вони виглядають. Ні клієнт, ні сервер не знають внутрішніх класів одне одного —
// тільки ці типи. Тому сервер можна оновити або запустити на іншому Mac, не змінюючи UI.
//
// Обмін — по TCP: кожне повідомлення кодується в JSON і передається кадром
// «4 байти довжини (big-endian) + JSON» (див. `MessageCodec`).

/// Константи протоколу.
public enum ServerProtocol {
    /// Версія протоколу: клієнт і сервер звіряють її в `hello` / `welcome`.
    public static let version = 1
    /// Порт за замовчуванням.
    public static let defaultPort: UInt16 = 7878
    /// Сервер слухає лише цей Mac: відкритий назовні shell без автентифікації — дірка в безпеці.
    public static let defaultHost = "127.0.0.1"
    /// Найбільший допустимий кадр (захист від сміття в з'єднанні).
    public static let maxFrameSize = 4 * 1024 * 1024
}

/// Оболонка, яку сервер запускає для сесії.
public enum RemoteShell: String, Codable, Sendable, CaseIterable {
    case pwsh
    case zsh

    public var title: String {
        switch self {
        case .pwsh: return "PowerShell"
        case .zsh: return "zsh"
        }
    }
}

/// Опис сесії на сервері — для списку сесій і після під'єднання.
public struct RemoteSessionInfo: Codable, Sendable, Equatable, Identifiable {
    public var id: UUID
    public var shell: RemoteShell
    /// Поточна папка сесії.
    public var directory: String
    public var startedAt: Date
    /// Зараз виконується команда.
    public var isBusy: Bool
    /// Скільки клієнтів під'єднано (0 — сесія «від'єднана» і чекає).
    public var clients: Int
    public var lastCommand: String?
    /// Скільки команд виконано в сесії.
    public var commandCount: Int

    public init(id: UUID, shell: RemoteShell, directory: String, startedAt: Date,
                isBusy: Bool, clients: Int, lastCommand: String? = nil, commandCount: Int = 0) {
        self.id = id
        self.shell = shell
        self.directory = directory
        self.startedAt = startedAt
        self.isBusy = isBusy
        self.clients = clients
        self.lastCommand = lastCommand
        self.commandCount = commandCount
    }

    /// Короткий ідентифікатор для людей і для `:attach 3f2a`.
    public var shortID: String { Self.shortID(id) }

    public static func shortID(_ id: UUID) -> String {
        String(id.uuidString.prefix(8)).lowercased()
    }
}

/// Шматок виводу сесії (один рядок stdout або stderr).
public struct OutputChunk: Codable, Sendable, Equatable {
    public var text: String
    public var isError: Bool

    public init(text: String, isError: Bool = false) {
        self.text = text
        self.isError = isError
    }
}

/// Запити клієнта до сервера.
public enum ClientMessage: Codable, Sendable, Equatable {
    /// Перше повідомлення після з'єднання.
    case hello(client: String, protocolVersion: Int)
    /// Нова сесія з оболонкою `shell` у папці `directory`. Відповідь — `sessionOpened`, коли оболонка готова.
    case openSession(shell: RemoteShell, directory: String)
    /// Під'єднатися до вже наявної сесії: `selector` — початок її ідентифікатора;
    /// `nil` — остання від'єднана. Відповідь — `sessionAttached` з останнім виводом.
    case attachSession(selector: String?)
    /// Виконати рядок у сесії. `commandID` повернеться в `commandFinished`.
    case runCommand(sessionID: UUID, commandID: UUID, text: String)
    /// ⌃C для команди, що виконується.
    case interrupt(sessionID: UUID)
    /// Завершити сесію (оболонку на сервері).
    case closeSession(sessionID: UUID)
    /// Список сесій сервера.
    case listSessions
}

/// Відповіді й події сервера.
public enum ServerMessage: Codable, Sendable, Equatable {
    case welcome(server: String, protocolVersion: Int, host: String)
    case sessionOpened(RemoteSessionInfo)
    case sessionAttached(RemoteSessionInfo, backlog: [OutputChunk])
    /// Вивід сесії — отримують усі клієнти, під'єднані до неї.
    case output(sessionID: UUID, chunk: OutputChunk)
    /// Команда завершилась; `commandID` — того клієнта, що її запустив.
    case commandFinished(sessionID: UUID, commandID: UUID, exitCode: Int, directory: String)
    case sessionClosed(sessionID: UUID, reason: String)
    case sessions([RemoteSessionInfo])
    /// Помилка запиту (людський текст).
    case failure(message: String)
}
