import Foundation

// Лабораторна робота 7 — патерн «Міст» (Bridge).
//
// У терміналу дві незалежні ієрархії:
//   • абстракція — ЯК користувач працює з сесією: блоки виводу, стан, історія команд
//     (`TerminalSession` і її уточнення `InteractiveSession`, `PrivateSession`);
//   • реалізація — ДЕ виконуються команди: локальний pwsh, pwsh у пісочниці, демо без pwsh,
//     а в ЛР9 — віддалений сервер (`SessionBackend` і його реалізації).
// Абстракція тримає посилання `backend` («міст») і звертається лише до протоколу `SessionBackend`,
// тому будь-яку сесію можна поєднати з будь-яким бекендом і навіть замінити бекенд
// під час роботи, не змінюючи жодного рядка інтерфейсу. Без мосту знадобилося б
// 2 × 3 = 6 класів (звичайна-локальна, приватна-локальна, звичайна-пісочниця, …).
// У Swift роль інтерфейсу Implementor з посібника виконує протокол (protocol).

/// Різновид бекенду — для меню перемикання і фабрики в `AppEnvironment`.
/// `zsh` (ЛР8) — звичайна оболонка macOS; додана в кінець, щоб гарячі клавіші ЛР7 (⌃⌥1…⌃⌥3) не змінилися.
/// `remote`, `remoteZsh` (ЛР9) — сесія на сервері poshterm-server (⌃⌥5, ⌃⌥6).
enum BackendKind: String, CaseIterable, Identifiable, Sendable {
    case local
    case sandbox
    case demo
    case zsh
    case remote
    case remoteZsh

    var id: String { rawValue }

    var title: String {
        switch self {
        case .local: return L("Локальний pwsh")
        case .sandbox: return L("Пісочниця")
        case .demo: return L("Демо без pwsh")
        case .zsh: return L("zsh (Термінал macOS)")
        case .remote: return L("Сервер · PowerShell")
        case .remoteZsh: return L("Сервер · zsh")
        }
    }

    var symbol: String {
        switch self {
        case .local: return "desktopcomputer"
        case .sandbox: return "shippingbox"
        case .demo: return "theatermasks"
        case .zsh: return "apple.terminal"
        case .remote, .remoteZsh: return "server.rack"
        }
    }

    /// Мова команд цього бекенду (лексер ЛР8 і вигляд промпту).
    var dialect: ShellDialect { self == .zsh || self == .remoteZsh ? .zsh : .powershell }

    /// Команди виконуються на сервері (ЛР9).
    var isRemote: Bool { self == .remote || self == .remoteZsh }

    /// Той самий «де виконувати», але інша оболонка — для перемикача PowerShell / zsh угорі вікна.
    /// Пісочниця й демо бувають лише з PowerShell, тож zsh для них — локальний zsh.
    func switching(to dialect: ShellDialect, powerShellFallback: BackendKind = .local) -> BackendKind {
        guard dialect != self.dialect else { return self }
        switch (self, dialect) {
        case (.remote, .zsh): return .remoteZsh
        case (.remoteZsh, .powershell): return .remote
        case (_, .zsh): return .zsh
        default: return powerShellFallback
        }
    }

    /// Та сама оболонка, але на сервері (`true`) або на цьому Mac (`false`).
    func moving(toServer: Bool, powerShellFallback: BackendKind = .local) -> BackendKind {
        switch (dialect, toServer) {
        case (.powershell, true): return .remote
        case (.zsh, true): return .remoteZsh
        case (.powershell, false): return isRemote ? powerShellFallback : self
        case (.zsh, false): return .zsh
        }
    }

    /// Пояснення для підказки в меню.
    var summary: String {
        switch self {
        case .local: return L("PowerShell 7 на цьому Mac, у ваших папках")
        case .sandbox: return L("pwsh у тимчасовій папці з навчальними файлами; папка видаляється після закриття")
        case .demo: return L("імітація кількох команд без PowerShell — для демонстрації і тестів")
        case .zsh: return L("звичайна оболонка macOS /bin/zsh, як у Terminal.app")
        case .remote: return L("PowerShell на сервері poshterm-server (TCP); довга команда не зупиняється при закритті вкладки")
        case .remoteZsh: return L("zsh на сервері poshterm-server (TCP); довга команда не зупиняється при закритті вкладки")
        }
    }
}

/// Подія від бекенду до сесії. Бекенд нічого не знає про блоки виводу й історію:
/// він лише повідомляє, що сталося.
enum BackendEvent: Equatable, Sendable {
    /// Бекенд запущено і він чекає на команди; `directory` — початкова папка.
    case ready(directory: String)
    /// Рядок виводу (stdout або stderr).
    case output(String, isError: Bool)
    /// Бекенд несподівано зупинився (процес завершився). `duringStartup` — ще до `ready`.
    case terminated(status: Int32, duringStartup: Bool)
    /// Бекенд недоступний і сам не відновиться (ЛР9: сервер не запущено, з'єднання втрачено).
    /// Сесія не перезапускає його в циклі — повторне підключення буде з наступною командою.
    case unavailable(String)
}

/// Результат однієї команди.
struct CommandOutcome: Equatable, Sendable {
    var exitCode: Int
    /// Поточна папка після команди (`cd` змінює промпт), `nil` — не змінилась або невідомо.
    var directory: String?
}

/// Помилка запуску бекенду з повідомленням українською для блоку виводу.
struct BackendError: Error, Equatable, LocalizedError {
    /// Повне повідомлення для блоку виводу.
    var message: String
    /// Коротко — для підказки в рядку вводу.
    var summary: String

    init(message: String, summary: String? = nil) {
        self.message = message
        self.summary = summary ?? message
    }

    var errorDescription: String? { message }
}

/// Implementor з посібника: спільний інтерфейс усіх місць виконання команд.
@MainActor
protocol SessionBackend: AnyObject {
    var kind: BackendKind { get }
    /// Мова команд (ЛР8): PowerShell або zsh — від неї залежать підсвічування і промпт.
    var dialect: ShellDialect { get }
    /// Короткий опис для службового рядка «PoshTerm · …» і заголовка панелі.
    var detail: String { get }
    /// Що показувати як «~» у промпті (у пісочниці — її папка).
    var homeDirectory: String { get }
    /// Куди бекенд надсилає події (встановлює сесія).
    var onEvent: (@MainActor (BackendEvent) -> Void)? { get set }
    /// Запущено і не виконує команду.
    var isReady: Bool { get }

    /// Запуск у папці; про готовність бекенд повідомить подією `.ready`. Помилка — `BackendError`.
    func start(in directory: String) throws
    /// Виконати команду і дочекатися її завершення; вивід приходить подіями `.output`.
    func run(_ command: String) async -> CommandOutcome
    /// ⌃C.
    func interrupt()
    /// Остаточна зупинка (закриття панелі або заміна бекенду).
    func stop()
}

extension SessionBackend {
    /// Демо й тестові бекенди говорять мовою PowerShell.
    var dialect: ShellDialect { kind.dialect }
}
