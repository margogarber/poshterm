import Foundation
import Combine

/// Ініціатор (Invoker) патерну «Команда».
///
/// Не знає конкретних класів команд: лише перевіряє `isEnabled`, викликає `execute()`,
/// записує дію в журнал і, якщо її можна скасувати, кладе в стек скасування.
/// Стек обмежений: найстаріша команда, що випала з нього, отримує `discard()`
/// (так закрита панель нарешті завершує свій процес pwsh).
@MainActor
final class CommandInvoker: ObservableObject {
    struct LogEntry: Identifiable, Equatable {
        let id = UUID()
        var commandID: String
        var title: String
        var date = Date()
        var undone = false
    }

    @Published private(set) var log: [LogEntry] = []
    @Published private(set) var undoStack: [any TerminalCommand] = []

    let undoLimit: Int
    static let logLimit = 100

    init(undoLimit: Int = 20) {
        self.undoLimit = undoLimit
    }

    var canUndo: Bool { !undoStack.isEmpty }
    var undoTitle: String? { undoStack.last?.title }

    /// Виконати команду. Повертає `false`, якщо команда зараз недоступна.
    @discardableResult
    func execute(_ command: any TerminalCommand) -> Bool {
        guard command.isEnabled else { return false }
        // Назву беремо до виконання: після нього вона може змінитися (напр. «Скасувати: …»).
        let entry = LogEntry(commandID: command.id, title: command.title)
        command.execute()
        if command.isLogged { append(entry) }
        if command.isUndoable {
            undoStack.append(command)
            if undoStack.count > undoLimit {
                undoStack.removeFirst().discard()
            }
        }
        return true
    }

    /// Скасувати останню команду зі стеку.
    @discardableResult
    func undoLast() -> Bool {
        guard let command = undoStack.popLast() else { return false }
        command.undo()
        append(LogEntry(commandID: command.id, title: command.title, undone: true))
        return true
    }

    /// Закриття вікна: усі команди в стеку звільняють ресурси.
    func discardAll() {
        let commands = undoStack
        undoStack.removeAll()
        commands.forEach { $0.discard() }
    }

    private func append(_ entry: LogEntry) {
        log.append(entry)
        if log.count > Self.logLimit { log.removeFirst(log.count - Self.logLimit) }
    }
}
