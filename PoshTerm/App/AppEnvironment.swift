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

    /// Нова панель терміналу (вкладка або половина split): власна сесія pwsh і контекст стратегій.
    /// - Parameter directory: папка, у якій стартує pwsh; `nil` — домашня.
    func makePane(in directory: String?) -> TerminalPane {
        let session = TerminalSession(
            history: history,
            directory: directory ?? FileManager.default.homeDirectoryForCurrentUser.path)
        return TerminalPane(dispatcher: CommandDispatcher(session: session, assistant: assistant))
    }
}
