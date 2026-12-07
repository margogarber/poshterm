import AppKit

/// Результат інтерпретації рядка: дерево, кольорові ділянки та знайдені команди.
struct SyntaxAnalysis {
    let dialect: ShellDialect
    let tree: ScriptExpression
    let spans: [SyntaxHighlighter.Span]
    let commands: [CommandUsage]
    let hasUnclosedGroup: Bool

    /// Перша команда рядка — для довідки (:help, бічна панель).
    var firstCommand: CommandUsage? { commands.first }

    /// Команда, що може безповоротно видалити дані чи змінити систему (жовта плашка в рядку вводу).
    var dangerousCommand: CommandUsage? {
        commands.first { DangerRules.isDangerous($0) }
    }
}

/// Клієнт патерну «Інтерпретатор» (ЛР8): розбирає рядок і запускає інтерпретацію дерева.
///
/// До ЛР8 тут були регулярні вирази, які фарбували, наприклад, усі слова вигляду Verb-Noun —
/// навіть у ролі аргументу. Тепер колір залежить від місця слова в граматиці: `ls` на початку
/// команди — ім'я команди, а `ls` після `Get-Help` — звичайний аргумент.
enum SyntaxHighlighter {
    struct Span: Equatable {
        var range: NSRange
        var kind: TokenKind
    }

    static func analyze(_ text: String, dialect: ShellDialect = .powershell) -> SyntaxAnalysis {
        let tree = SyntaxParser.parse(text, dialect: dialect)
        let context = HighlightContext(dialect: dialect)
        tree.interpret(context)
        return SyntaxAnalysis(dialect: dialect, tree: tree, spans: context.spans,
                              commands: context.commands, hasUnclosedGroup: context.hasUnclosedGroup)
    }

    /// Неперетинні ділянки тексту з типом токена (індекси — UTF-16, як у NSString).
    static func spans(in text: String, dialect: ShellDialect = .powershell) -> [Span] {
        analyze(text, dialect: dialect).spans
    }

    static func highlight(_ text: String, palette: SyntaxPalette,
                          dialect: ShellDialect = .powershell) -> NSMutableAttributedString {
        let result = NSMutableAttributedString(string: text, attributes: palette.attributes(for: nil))
        let length = result.length
        for span in spans(in: text, dialect: dialect) where NSMaxRange(span.range) <= length {
            result.addAttributes(palette.attributes(for: span.kind), range: span.range)
        }
        return result
    }

    /// Лише кольори (без шрифту) — для тимчасових атрибутів рядка вводу.
    static func colors(for text: String, palette: SyntaxPalette,
                       dialect: ShellDialect) -> [(range: NSRange, color: NSColor)] {
        spans(in: text, dialect: dialect).compactMap { span in
            palette.styles[span.kind].map { (range: span.range, color: $0.color) }
        }
    }
}

/// Правила «небезпечних» команд над результатом інтерпретації — те саме дерево, інше використання.
/// На відміну від регулярного виразу, `rm` тут — саме ім'я команди, а не слово в рядку чи коментарі.
enum DangerRules {
    static let removers: Set<String> = ["remove-item", "rm", "del", "ri", "rmdir", "rd", "erase", "srm"]
    static let alwaysDangerous: Set<String> = [
        "sudo", "doas", "format-volume", "clear-disk", "stop-computer", "restart-computer",
        "shutdown", "reboot", "halt", "mkfs", "dd",
    ]

    static func isDangerous(_ usage: CommandUsage) -> Bool {
        let name = (usage.name as NSString).lastPathComponent.lowercased()
        if alwaysDangerous.contains(name) { return true }
        if removers.contains(name) { return usage.parameters.contains(where: isRecursiveOrForce) }
        if name == "chmod" || name == "chown" { return usage.parameters.contains { $0 == "-R" } }
        if name == "diskutil", let action = usage.arguments.first?.lowercased() {
            return action.hasPrefix("erase") || action.hasPrefix("zero") || action.hasPrefix("partition")
        }
        return false
    }

    // MARK: - Курсова: перевірка «що станеться» без змін (-WhatIf)

    /// Командлети (і їхні аліаси в pwsh на macOS), які підтримують -WhatIf.
    /// Системні утиліти macOS (`rm`, `rmdir`, `diskutil`) його не знають — для них кнопки немає.
    static let whatIfCommands: Set<String> = [
        "remove-item", "ri", "del", "erase", "clear-content", "set-content", "clear-item",
        "move-item", "stop-process", "format-volume", "clear-disk", "stop-computer", "restart-computer",
    ]

    static func supportsWhatIf(_ usage: CommandUsage) -> Bool {
        whatIfCommands.contains(usage.name.lowercased())
    }

    /// Та сама команда, але в блоці з `$WhatIfPreference = $true`: кожен командлет у ньому
    /// лише описує, що зробив би («What if: Performing the operation …»), і нічого не змінює.
    /// Так -WhatIf діє на всі командлети конвеєра, а не лише на останній.
    static func whatIfPreview(_ command: String) -> String {
        "& { $WhatIfPreference = $true; \(command) }"
    }

    /// -Recurse / -Force (PowerShell, можна скорочувати: -rec, -fo) або -r -R -f -rf (Unix).
    static func isRecursiveOrForce(_ parameter: String) -> Bool {
        if parameter.hasPrefix("--") {
            return ["--recursive", "--force"].contains(parameter.lowercased())
        }
        let flags = parameter.dropFirst()
        let lower = flags.lowercased()
        if lower.count >= 2, "recurse".hasPrefix(lower) || "force".hasPrefix(lower) { return true }
        // Короткі прапорці Unix: -r, -rf, -Rf
        if flags.count <= 3, flags.allSatisfy(\.isLetter) {
            return flags.contains { $0 == "r" || $0 == "R" || $0 == "f" }
        }
        return false
    }
}
