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
    let databaseWarning: String?

    init() {
        let database: AppDatabase
        var warning: String?
        do {
            database = try AppDatabase.openDefault()
        } catch {
            warning = "Файл БД недоступний (\(error.localizedDescription)). Дані зберігаються лише до закриття програми."
            // БД у пам'яті створюється без файлу і не може не відкритися.
            database = try! AppDatabase.inMemory()
        }
        history = SQLiteHistoryRepository(database)
        theme = ThemeStore(repository: SQLiteProfileRepository(database))
        assistant = OllamaClient()
        databaseWarning = warning
    }

    /// Бекенд для нових панелей: локальний pwsh, а якщо його немає — демо (ЛР7),
    /// щоб термінал відкривався і на Mac без PowerShell.
    let defaultBackend: BackendKind = PwshProcess.locate() == nil ? .demo : .local

    /// Фабрика реалізацій мосту (ЛР7).
    func makeBackend(_ kind: BackendKind) -> any SessionBackend {
        switch kind {
        case .local: return LocalPwshBackend()
        case .sandbox: return SandboxPwshBackend()
        case .demo: return DemoBackend(startupDelay: .milliseconds(300))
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
