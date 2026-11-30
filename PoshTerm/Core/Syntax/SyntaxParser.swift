import Foundation

/// Синтаксичний аналізатор (рекурсивний спуск): будує з лексем абстрактне синтаксичне дерево.
///
///     Script   := Pipeline ((';' | NL | '&&' | '||') Pipeline)*
///     Pipeline := Command ('|' Command)*
///     Command  := (Keyword | Assignment)* Name? Element*
///     Element  := Parameter | Argument | Variable | Literal | Operator | Keyword | Comment | Group
///     Group    := ('(' | '{' | '$(' | '@(') Script (')' | '}')
///
/// Ім'я команди — перше «голе» слово, перед яким можуть стояти лише ключові слова й присвоєння
/// (`if grep …` у zsh, `$files = Get-ChildItem` у PowerShell).
/// Розбір ніколи не падає: незакрита дужка чи лапка просто закінчується разом з рядком —
/// так підсвічування працює і на недописаній команді в рядку вводу.
struct SyntaxParser {
    private let lexemes: [Lexeme]
    private var position = 0

    init(lexemes: [Lexeme]) {
        self.lexemes = lexemes
    }

    static func parse(_ text: String, dialect: ShellDialect) -> ScriptExpression {
        var parser = SyntaxParser(lexemes: dialect.lexer.tokenize(text))
        return parser.parseScript(nested: false)
    }

    private func peek() -> Lexeme? {
        position < lexemes.count ? lexemes[position] : nil
    }

    private static func isChain(_ lexeme: Lexeme) -> Bool {
        lexeme.kind == .operator && (lexeme.text == "&&" || lexeme.text == "||")
    }

    mutating func parseScript(nested: Bool) -> ScriptExpression {
        var statements: [any SyntaxExpression] = []
        while let lexeme = peek() {
            if lexeme.kind == .groupClose, nested { break }
            if lexeme.kind == .separator || Self.isChain(lexeme) {
                statements.append(OperatorExpression(lexeme: lexeme))
                position += 1
                continue
            }
            let before = position
            statements.append(parsePipeline(nested: nested))
            if position == before { position += 1 }     // захист від зациклення
        }
        return ScriptExpression(statements: statements)
    }

    private mutating func parsePipeline(nested: Bool) -> PipelineExpression {
        var commands = [parseCommand(nested: nested)]
        var pipes: [OperatorExpression] = []
        while let lexeme = peek(), lexeme.kind == .pipe {
            pipes.append(OperatorExpression(lexeme: lexeme))
            position += 1
            commands.append(parseCommand(nested: nested))
        }
        return PipelineExpression(commands: commands, pipes: pipes)
    }

    private mutating func parseCommand(nested: Bool) -> CommandExpression {
        var elements: [any SyntaxExpression] = []
        var name: CommandNameExpression?
        var expectsName = true

        loop: while let lexeme = peek() {
            switch lexeme.kind {
            case .pipe, .separator:
                break loop
            case .operator where Self.isChain(lexeme):
                break loop
            case .groupClose:
                if nested { break loop }
                position += 1                                   // зайва дужка
                elements.append(OperatorExpression(lexeme: lexeme))
            case .groupOpen:
                position += 1
                var inner = SyntaxParser(lexemes: lexemes, position: position)
                let body = inner.parseScript(nested: true)
                position = inner.position
                var close: Lexeme?
                if let next = peek(), next.kind == .groupClose {
                    close = next
                    position += 1
                }
                elements.append(GroupExpression(open: lexeme, body: body, close: close))
                expectsName = false
            case .word where expectsName:
                position += 1
                let expression = CommandNameExpression(lexeme: lexeme)
                name = expression
                elements.append(expression)
                expectsName = false
            default:
                position += 1
                elements.append(Self.terminal(for: lexeme))
                switch lexeme.kind {
                case .keyword, .assignment, .comment:
                    break                                       // ім'я команди ще попереду
                case .operator:
                    // $x = Get-Date, & ./script.ps1 — після присвоєння чи оператора виклику знову команда
                    expectsName = lexeme.text.hasSuffix("=") && lexeme.text != "==" || lexeme.text == "&"
                default:
                    expectsName = false
                }
            }
        }
        return CommandExpression(name: name, elements: elements)
    }

    private init(lexemes: [Lexeme], position: Int) {
        self.lexemes = lexemes
        self.position = position
    }

    /// Лексема → термінальний вираз.
    static func terminal(for lexeme: Lexeme) -> any SyntaxExpression {
        switch lexeme.kind {
        case .parameter: return ParameterExpression(lexeme: lexeme)
        case .variable, .assignment: return VariableExpression(lexeme: lexeme)
        case .string, .number: return LiteralExpression(lexeme: lexeme)
        case .operator, .pipe, .separator, .groupOpen, .groupClose: return OperatorExpression(lexeme: lexeme)
        case .keyword: return KeywordExpression(lexeme: lexeme)
        case .comment: return CommentExpression(lexeme: lexeme)
        case .word, .typeLiteral: return ArgumentExpression(lexeme: lexeme)
        }
    }
}
