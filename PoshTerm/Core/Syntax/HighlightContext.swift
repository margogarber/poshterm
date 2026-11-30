import Foundation

/// Виклик команди, знайдений інтерпретатором: ім'я, параметри й аргументи.
struct CommandUsage: Equatable {
    var name: String
    var range: NSRange
    var parameters: [String] = []
    var arguments: [String] = []
}

/// Контекст патерну «Інтерпретатор»: інформація, глобальна для всього дерева.
///
/// Вирази нічого не повертають — вони «пишуть» у контекст: ділянки тексту з типом токена
/// (кольори бере вже клієнт з теми, ЛР6) і перелік викликаних команд з параметрами.
final class HighlightContext {
    let dialect: ShellDialect
    private(set) var spans: [SyntaxHighlighter.Span] = []
    private(set) var commands: [CommandUsage] = []
    /// Глибина вкладеності дужок і чи всі вони закриті.
    private(set) var depth = 0
    private(set) var hasUnclosedGroup = false

    /// Відкриті команди: індекси в `commands` (`nil` — команда без імені, напр. `$x = 5`).
    private var openCommands: [Int?] = []

    init(dialect: ShellDialect) {
        self.dialect = dialect
    }

    func mark(_ range: NSRange, as kind: TokenKind) {
        guard range.length > 0 else { return }
        // Сусідні ділянки одного типу зливаються в одну.
        if let last = spans.last, last.kind == kind, NSMaxRange(last.range) == range.location {
            spans[spans.count - 1].range.length += range.length
        } else {
            spans.append(SyntaxHighlighter.Span(range: range, kind: kind))
        }
    }

    func beginCommand(named name: Lexeme?) {
        guard let name else {
            openCommands.append(nil)
            return
        }
        commands.append(CommandUsage(name: name.text, range: name.range))
        openCommands.append(commands.count - 1)
    }

    func endCommand() {
        _ = openCommands.popLast()
    }

    func recordParameter(_ text: String) {
        guard let index = openCommands.last ?? nil else { return }
        commands[index].parameters.append(text)
    }

    func recordArgument(_ text: String) {
        guard let index = openCommands.last ?? nil else { return }
        commands[index].arguments.append(text)
    }

    func enterGroup() {
        depth += 1
    }

    func leaveGroup(isClosed: Bool) {
        depth -= 1
        if !isClosed { hasUnclosedGroup = true }
    }
}
