import Foundation
import Combine

/// Збирає залежності застосунку в одному місці (composition root):
/// БД → репозиторії → сховище теми, AI-помічник. Вікна отримують лише протоколи.
@MainActor
final class AppEnvironment: ObservableObject {
    let history: any HistoryRepository
    let theme: ThemeStore
    /// AI-помічник для стратегії `AIAssistStrategy` (локальна модель Ollama).
    let assistant: any CommandAssistant
    /// Картки довідки (ЛР2) — для вбудованої команди `:help` (ЛР8).
    let helpCards: any HelpCardRepository
    /// Tab-автодоповнення через TabExpansion2 у фоновому pwsh (курсова).
    let completion: PwshCompletionService
    let databaseWarning: String?

    init() {
        let database: AppDatabase
        var warning: String?
        do {
            database = try AppDatabase.openDefault()
        } catch {
            warning = L("Файл БД недоступний (%@). Дані зберігаються лише до закриття програми.", error.localizedDescription)
            // БД у пам'яті створюється без файлу і не може не відкритися.
            database = try! AppDatabase.inMemory()
        }
        history = SQLiteHistoryRepository(database)
        theme = ThemeStore(repository: SQLiteProfileRepository(database))
        assistant = OllamaClient()
        helpCards = SQLiteHelpCardRepository(database)
        completion = PwshCompletionService()
        completion.warmUp()
        databaseWarning = warning
    }

    /// Оболонка нових вкладок — вибір у налаштуваннях («Загальні»).
    static let defaultShellKey = "defaultShell"

    /// Бекенд для нових панелей: обрана оболонка; PowerShell без pwsh — демо (ЛР7),
    /// щоб термінал відкривався і на Mac без PowerShell.
    var defaultBackend: BackendKind {
        if UserDefaults.standard.string(forKey: Self.defaultShellKey) == ShellDialect.zsh.rawValue { return .zsh }
        return PwshProcess.locate() == nil ? .demo : .local
    }

    /// PowerShell на цьому Mac: справжній pwsh або демо, якщо його немає.
    var localPowerShell: BackendKind { PwshProcess.locate() == nil ? .demo : .local }

    /// Фабрика реалізацій мосту (ЛР7; zsh — ЛР8; сервер — ЛР9).
    func makeBackend(_ kind: BackendKind) -> any SessionBackend {
        switch kind {
        case .local: return LocalPwshBackend()
        case .sandbox: return SandboxPwshBackend()
        case .demo: return DemoBackend(startupDelay: .milliseconds(300))
        case .zsh: return LocalZshBackend()
        case .remote, .remoteZsh: return RemoteServerBackend(kind: kind)
        }
    }

    /// Нова панель терміналу (вкладка або половина split): власна сесія і контекст стратегій.
    /// Абстракцію (звичайна чи приватна сесія) і реалізацію (бекенд) обирають незалежно — це і є міст.
    /// - Parameter directory: папка, у якій стартує сесія; `nil` — домашня.
    func makePane(in directory: String?, backend kind: BackendKind? = nil, isPrivate: Bool = false) -> TerminalPane {
        let folder = directory ?? FileManager.default.homeDirectoryForCurrentUser.path
        let backend = makeBackend(kind ?? defaultBackend)
        let session: TerminalSession = isPrivate
            ? PrivateSession(history: history, directory: folder, backend: backend)
            : InteractiveSession(history: history, directory: folder, backend: backend)
        return TerminalPane(dispatcher: CommandDispatcher(session: session, assistant: assistant),
                            makeBackend: { [unowned self] kind in self.makeBackend(kind) })
    }
}
