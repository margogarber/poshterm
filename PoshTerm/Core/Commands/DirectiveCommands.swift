import Foundation

// ЛР8: вбудовані команди (:theme, :split, :shell …) — ще одна команда ЛР5.
// Вона розбирає рядок інтерпретатором міні-мови і виконує дерево в контексті вікна.

/// Контекст інтерпретації вбудованих команд для конкретного вікна і панелі.
@MainActor
final class TerminalDirectiveContext: DirectiveContext {
    let center: CommandCenter
    let pane: TerminalPane
    private(set) var lines: [OutputLine] = []
    private(set) var shellCommand: String?

    init(center: CommandCenter, pane: TerminalPane) {
        self.center = center
        self.pane = pane
    }

    var theme: ThemeStore? { center.theme }
    var workspace: WorkspaceModel { center.workspace }

    @discardableResult
    func perform(_ command: any TerminalCommand) -> Bool {
        center.perform(command)
    }

    func helpCard(for name: String) -> HelpCard? {
        guard let repository = center.helpCards else { return nil }
        return try? repository.card(for: name)
    }

    func print(_ line: String) {
        lines.append(OutputLine(text: line, isError: false))
    }

    func fail(_ message: String) {
        lines.append(OutputLine(text: message, isError: true))
    }

    func runInShell(_ command: String) {
        shellCommand = command
    }

    /// Курсова: команда йде у фоновий pwsh; таблиця відкривається на панелі, помилка — окремим блоком.
    func showGrid(for command: String) throws {
        guard let provider = center.objectTables else {
            throw DirectiveError(message: L("Таблиці зараз недоступні"))
        }
        let pane = self.pane
        let directory = pane.session.workingDirectory
        Task { @MainActor in
            switch await provider.table(for: command, directory: directory) {
            case .success(let table):
                pane.grid = table
            case .failure(let error):
                pane.session.appendDirectiveBlock(":grid " + command,
                                                  lines: [OutputLine(text: error.message, isError: true)], exitCode: 1)
            }
        }
    }
}

/// Виконати вбудовану команду з рядка вводу (Enter на «:…»).
/// Результат показується окремим блоком у панелі і записується в історію, як звичайна команда.
@MainActor
final class RunDirectiveCommand: TerminalCommand {
    let id = "session.directive"
    let category = CommandCategory.session
    let symbol = "chevron.left.forwardslash.chevron.right"

    let text: String
    private let pane: TerminalPane
    private unowned let center: CommandCenter
    /// Код результату (0 — успіх) — для тестів.
    private(set) var exitCode: Int?

    init(_ text: String, in pane: TerminalPane, center: CommandCenter) {
        self.text = text.trimmingCharacters(in: .whitespacesAndNewlines)
        self.pane = pane
        self.center = center
    }

    var title: String { L("Виконати: %@", text) }

    var isEnabled: Bool { !text.isEmpty && !pane.session.isExecuting }

    func execute() {
        pane.input = ""
        let context = TerminalDirectiveContext(center: center, pane: pane)
        var code = 0
        do {
            let expression = try DirectiveParser.parse(text)       // дерево виразів
            try expression.interpret(context)                       // інтерпретація в контексті вікна
        } catch let error as DirectiveError {
            context.fail(error.message)
            code = 1
        } catch {
            context.fail(error.localizedDescription)
            code = 1
        }
        exitCode = code
        pane.session.appendDirectiveBlock(text, lines: context.lines, exitCode: code)
        if let command = context.shellCommand {
            center.submit(command, in: pane)
        }
    }
}
