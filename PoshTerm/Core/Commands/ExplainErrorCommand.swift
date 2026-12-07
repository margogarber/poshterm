import Foundation

// Курсова — «Пояснити помилку» (AI).
//
// Команда завершилась з помилкою → одна кнопка надсилає локальній моделі Ollama саму команду,
// папку, код виходу й останні рядки виводу. Відповідь приходить у звичному форматі пропозиції
// {command, explanation, dangerous}: пояснення — чому сталася помилка, команда — виправлений варіант.
// Виправлена команда, як і будь-яка пропозиція AI, лише вставляється в рядок вводу.

@MainActor
enum ErrorExplanation {
    /// Не більше стількох останніх рядків виводу йде в модель (решта — шум для неї).
    static let maxLines = 40

    /// Короткий запит, видимий у блоці виводу та історії.
    static func question(for block: OutputBlock) -> String {
        "?? " + L("поясни помилку і виправ команду: %@", block.command)
    }

    /// Повний контекст для моделі (англійською, бо так модель відповідає стабільніше; пояснення — українською).
    static func context(for block: OutputBlock) -> String {
        let output = block.lines.suffix(maxLines).map(\.text).joined(separator: "\n")
        return """
        The command below failed. Explain the cause IN UKRAINIAN in "explanation" and put a corrected \
        command for the same shell in "command" (or the same command if it cannot be fixed).
        Shell: \(block.dialect.title)
        Command: \(block.command)
        Folder: \(block.directory)
        Exit code: \(block.exitCode ?? -1)
        Output (last \(maxLines) lines):
        \(output.prefix(4000))
        """
    }

    /// Остання команда оболонки, що завершилась з помилкою (не AI і не вбудована).
    static func lastFailedBlock(in blocks: [OutputBlock]) -> OutputBlock? {
        guard let last = blocks.last(where: { !$0.isSystem }),
              let code = last.exitCode, code != 0, code != 130,
              last.kind == .powershell || last.kind == .executable else { return nil }
        return last
    }
}

/// ⌥⌘E — пояснити останню помилку за допомогою AI-помічника.
@MainActor
final class ExplainErrorCommand: TerminalCommand {
    let id = "ai.explain-error"
    var title: String { L("Пояснити помилку (AI)") }
    let symbol = "sparkles"
    let category = CommandCategory.session
    let shortcut: CommandShortcut? = CommandShortcut(key: "e", modifiers: [.command, .option])

    private let pane: TerminalPane
    private(set) var task: Task<ExecutionResult?, Never>?

    init(pane: TerminalPane) {
        self.pane = pane
    }

    var block: OutputBlock? { ErrorExplanation.lastFailedBlock(in: pane.session.blocks) }

    var isEnabled: Bool { block != nil && !pane.session.isExecuting }

    func execute() {
        guard let block else { return }
        let dispatcher = pane.dispatcher
        (dispatcher.strategy(of: .ai) as? AIAssistStrategy)?.pendingContext = ErrorExplanation.context(for: block)
        let question = ErrorExplanation.question(for: block)
        task = Task { await dispatcher.run(question, source: .typed, forcing: .ai) }
    }
}
