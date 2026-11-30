import Foundation

// Команди історії (БД з ЛР2) і журналу команд.

/// Повторити команду з історії (⌘R — останню). Історія спільна для всіх вкладок,
/// бо читається з `HistoryRepository`, а виконується — в активній панелі.
/// Команда не виконує рядок сама, а створює і передає ініціатору `RunInputCommand`,
/// тож повтор потрапляє в журнал як звичайне виконання.
@MainActor
final class RerunFromHistoryCommand: TerminalCommand {
    let id = "history.rerun"
    let symbol = "arrow.clockwise"
    let category = CommandCategory.history
    let shortcut: CommandShortcut? = CommandShortcut(key: "r")

    private let pane: TerminalPane
    private let invoker: CommandInvoker
    private let explicitCommand: String?

    /// - Parameter command: що повторити; `nil` — останню команду з історії.
    init(pane: TerminalPane, invoker: CommandInvoker, command: String? = nil) {
        self.pane = pane
        self.invoker = invoker
        self.explicitCommand = command
    }

    var title: String { L("Повторити останню команду") }

    /// Що саме буде виконано.
    var command: String? {
        explicitCommand ?? pane.session.recentCommands(limit: 1).first
    }

    var isEnabled: Bool {
        guard let command else { return false }
        return pane.dispatcher.canRun(command, forcing: kind(for: command))
    }

    func execute() {
        guard let command else { return }
        invoker.execute(RunInputCommand(command, in: pane, source: .history, forcing: kind(for: command)))
    }

    /// В історії лише готові команди (запити до AI туди не пишуться), тому режим AI
    /// не застосовуємо: шлях до файлу — окремим процесом, усе інше — у PowerShell.
    private func kind(for command: String) -> ExecutionKind {
        let executable = pane.dispatcher.strategy(of: .executable)
        return executable.canHandle(command, in: pane.session.workingDirectory) ? .executable : .powershell
    }
}

/// Відкрити історію команд з БД (⌘Y).
@MainActor
final class ShowHistoryCommand: TerminalCommand {
    let id = "history.show"
    var title: String { L("Історія команд…") }
    let symbol = "clock.arrow.circlepath"
    let category = CommandCategory.history
    let shortcut: CommandShortcut? = CommandShortcut(key: "y")

    private let pane: TerminalPane

    init(pane: TerminalPane) {
        self.pane = pane
    }

    func execute() {
        pane.showsHistory = true
    }
}

/// Скасувати останню дію (⌥⌘Z). Одержувач цієї команди — сам ініціатор.
@MainActor
final class UndoLastCommand: TerminalCommand {
    let id = "history.undo"
    let symbol = "arrow.uturn.backward"
    let category = CommandCategory.history
    let shortcut: CommandShortcut? = CommandShortcut(key: "z", modifiers: [.command, .option])

    private let invoker: CommandInvoker

    init(invoker: CommandInvoker) {
        self.invoker = invoker
    }

    var title: String {
        invoker.undoTitle.map { L("Скасувати: %@", $0) } ?? L("Скасувати останню дію")
    }

    var isEnabled: Bool { invoker.canUndo }
    /// У журнал потрапляє сам факт скасування («скасовано: …»), а не ця службова команда.
    var isLogged: Bool { false }

    func execute() {
        invoker.undoLast()
    }
}

/// Показати палітру всіх команд (⇧⌘P).
@MainActor
final class ShowPaletteCommand: TerminalCommand {
    let id = "history.palette"
    var title: String { L("Палітра команд…") }
    let symbol = "command"
    let category = CommandCategory.history
    let shortcut: CommandShortcut? = CommandShortcut(key: "p", modifiers: [.command, .shift])
    let isLogged = false

    private let center: CommandCenter

    init(center: CommandCenter) {
        self.center = center
    }

    func execute() {
        center.showsPalette = true
    }
}
