import Foundation

// Вузли абстрактного синтаксичного дерева — класи патерну «Інтерпретатор».
//
//   AbstractExpression     → протокол `SyntaxExpression` з операцією `interpret(_:)`
//   TerminalExpression     → `CommandNameExpression`, `ParameterExpression`, `ArgumentExpression`,
//                            `VariableExpression`, `LiteralExpression`, `OperatorExpression`,
//                            `KeywordExpression`, `CommentExpression`
//   NonterminalExpression  → `ScriptExpression`, `PipelineExpression`, `CommandExpression`, `GroupExpression`
//   Context                → `HighlightContext`
//   Client                 → `SyntaxHighlighter` (вивід, рядок вводу, налаштування)
//
// Нетермінальний вираз спочатку інтерпретує дочірні вирази (рекурсивно), термінальний — це база рекурсії.
// У Swift роль абстрактного класу з посібника виконує протокол (protocol).

/// Абстрактний вираз: будь-який вузол дерева вміє інтерпретувати себе в контексті.
protocol SyntaxExpression {
    func interpret(_ context: HighlightContext)
}

// MARK: - Термінальні вирази (листки дерева)

/// Ім'я команди: Get-ChildItem, ls, git, ./build.sh.
struct CommandNameExpression: SyntaxExpression {
    let lexeme: Lexeme

    func interpret(_ context: HighlightContext) {
        context.mark(lexeme.range, as: .cmdlet)
    }
}

/// Іменований параметр команди: -Path, -Recurse, -la, --force.
struct ParameterExpression: SyntaxExpression {
    let lexeme: Lexeme

    func interpret(_ context: HighlightContext) {
        context.mark(lexeme.range, as: .parameter)
        context.recordParameter(lexeme.text)
    }
}

/// Позиційний аргумент або літерал типу ([int]) — звичайним кольором тексту.
struct ArgumentExpression: SyntaxExpression {
    let lexeme: Lexeme

    func interpret(_ context: HighlightContext) {
        context.recordArgument(lexeme.text)
    }
}

/// Змінна ($name, ${x}, $env:PATH) або присвоєння NAME=value у zsh.
struct VariableExpression: SyntaxExpression {
    let lexeme: Lexeme

    func interpret(_ context: HighlightContext) {
        context.mark(lexeme.range, as: .variable)
        context.recordArgument(lexeme.text)
    }
}

/// Рядок у лапках або число.
struct LiteralExpression: SyntaxExpression {
    let lexeme: Lexeme

    func interpret(_ context: HighlightContext) {
        context.mark(lexeme.range, as: lexeme.kind == .number ? .number : .string)
        context.recordArgument(lexeme.text)
    }
}

/// Оператор: |, -gt, =, &&, 2>&1, ;.
struct OperatorExpression: SyntaxExpression {
    let lexeme: Lexeme

    func interpret(_ context: HighlightContext) {
        // ; і новий рядок лише розділяють команди — їх не фарбуємо.
        guard lexeme.kind != .separator else { return }
        context.mark(lexeme.range, as: .operator)
    }
}

/// Ключове слово мови: if, foreach, then, fi.
struct KeywordExpression: SyntaxExpression {
    let lexeme: Lexeme

    func interpret(_ context: HighlightContext) {
        context.mark(lexeme.range, as: .keyword)
    }
}

/// Коментар до кінця рядка або <# … #>.
struct CommentExpression: SyntaxExpression {
    let lexeme: Lexeme

    func interpret(_ context: HighlightContext) {
        context.mark(lexeme.range, as: .comment)
    }
}

// MARK: - Нетермінальні вирази

/// Script := Pipeline (Separator Pipeline)* — увесь рядок або вміст дужок.
struct ScriptExpression: SyntaxExpression {
    let statements: [any SyntaxExpression]

    func interpret(_ context: HighlightContext) {
        for statement in statements { statement.interpret(context) }
    }
}

/// Pipeline := Command ('|' Command)* — вивід кожної команди йде на вхід наступної.
struct PipelineExpression: SyntaxExpression {
    let commands: [CommandExpression]
    let pipes: [OperatorExpression]

    func interpret(_ context: HighlightContext) {
        for (index, command) in commands.enumerated() {
            if index > 0, index - 1 < pipes.count { pipes[index - 1].interpret(context) }
            command.interpret(context)
        }
    }
}

/// Command := Name? Element* — одна команда з параметрами й аргументами.
/// Інтерпретація відкриває в контексті запис про команду, і її параметри потрапляють саме туди.
struct CommandExpression: SyntaxExpression {
    let name: CommandNameExpression?
    let elements: [any SyntaxExpression]

    func interpret(_ context: HighlightContext) {
        context.beginCommand(named: name?.lexeme)
        for element in elements { element.interpret(context) }
        context.endCommand()
    }
}

/// Group := '(' Script ')' | '{' Script '}' | '$(' Script ')' — вкладений скрипт, напр. блок Where-Object.
struct GroupExpression: SyntaxExpression {
    let open: Lexeme
    let body: ScriptExpression
    let close: Lexeme?

    func interpret(_ context: HighlightContext) {
        context.enterGroup()
        body.interpret(context)
        context.leaveGroup(isClosed: close != nil)
    }
}
