import Foundation

// Друга мова ЛР8 — вбудовані команди терміналу (міні-мова), найчистіший приклад «Інтерпретатора»:
//
//     Program   := Directive (';' Directive)*
//     Directive := ':' Name Argument*
//
//     :theme dark            :font 14             :size 120x40
//     :split                 :tab zsh             :shell zsh
//     :lang en               :help Get-ChildItem  :clear
//     :shell server          :attach 3f2a         (ЛР9: сесія на сервері poshterm-server)
//     :theme light; :font 16 — кілька команд через «;»
//
// `DirectiveParser` будує дерево з виразів, а `RunDirectiveCommand` інтерпретує його в контексті
// `DirectiveContext` (вікно терміналу). Вирази не змінюють вікно самі: вони створюють команди ЛР5
// (`ApplyThemeCommand`, `SplitPaneCommand`, `SwitchBackendCommand`…) і передають їх ініціатору,
// тож кожну дію видно в журналі й можна скасувати ⌥⌘Z.

/// Помилка розбору або виконання вбудованої команди — текст для блоку виводу.
struct DirectiveError: Error, Equatable {
    var message: String
}

/// Контекст інтерпретації: те, з чим працюють вбудовані команди.
@MainActor
protocol DirectiveContext: AnyObject {
    var theme: ThemeStore? { get }
    var workspace: WorkspaceModel { get }
    var pane: TerminalPane { get }
    /// Передати команду ЛР5 ініціатору (журнал і скасування).
    @discardableResult func perform(_ command: any TerminalCommand) -> Bool
    func helpCard(for name: String) -> HelpCard?
    /// Рядок у блок виводу вбудованої команди.
    func print(_ line: String)
    /// Команда оболонки, яку треба виконати після вбудованої (напр. `Get-Help` для :help).
    func runInShell(_ command: String)
    /// Курсова: виконати команду PowerShell у фоні й показати її об'єкти таблицею (:grid).
    func showGrid(for command: String) throws
}

/// Абстрактний вираз міні-мови.
protocol DirectiveExpression {
    @MainActor func interpret(_ context: any DirectiveContext) throws
}

// MARK: - Нетермінальний вираз

/// Кілька команд через «;» — інтерпретуються по черзі, перша помилка зупиняє решту.
struct SequenceDirective: DirectiveExpression {
    let parts: [any DirectiveExpression]

    @MainActor func interpret(_ context: any DirectiveContext) throws {
        for part in parts { try part.interpret(context) }
    }
}

// MARK: - Термінальні вирази

/// :theme dark | light | solarized
struct ThemeDirective: DirectiveExpression {
    let kind: ThemeKind

    @MainActor func interpret(_ context: any DirectiveContext) throws {
        guard let theme = context.theme else { throw DirectiveError(message: L("Оформлення зараз недоступне")) }
        if theme.matchingTheme != kind {
            guard context.perform(ApplyThemeCommand(kind, theme: theme)) else {
                throw DirectiveError(message: theme.lastError ?? L("Не вдалося застосувати тему"))
            }
        }
        context.print(L("Тема: %@", kind.title))
    }
}

/// :font 14 — розмір шрифту профілю.
struct FontSizeDirective: DirectiveExpression {
    static let range = 8...48
    let size: Int

    @MainActor func interpret(_ context: any DirectiveContext) throws {
        guard let theme = context.theme else { throw DirectiveError(message: L("Оформлення зараз недоступне")) }
        var profile = theme.profile
        profile.fontSize = Double(size)
        guard theme.restore(profile: profile, colors: theme.colors) else {
            throw DirectiveError(message: theme.lastError ?? L("Не вдалося зберегти профіль"))
        }
        context.print(L("Розмір шрифту: %ld pt", size))
    }
}

/// :size 120x40 — розмір вікна в символах.
struct WindowSizeDirective: DirectiveExpression {
    let columns: Int
    let rows: Int

    @MainActor func interpret(_ context: any DirectiveContext) throws {
        guard let theme = context.theme else { throw DirectiveError(message: L("Оформлення зараз недоступне")) }
        var profile = theme.profile
        profile.columns = columns
        profile.rows = rows
        guard theme.restore(profile: profile, colors: theme.colors) else {
            throw DirectiveError(message: theme.lastError ?? L("Не вдалося зберегти профіль"))
        }
        context.print(L("Розмір вікна: %ld × %ld символів", columns, rows))
    }
}

/// :split — розділити вкладку.
struct SplitDirective: DirectiveExpression {
    @MainActor func interpret(_ context: any DirectiveContext) throws {
        guard context.perform(SplitPaneCommand(workspace: context.workspace)) else {
            throw DirectiveError(message: L("Вкладку вже розділено на дві панелі"))
        }
        context.print(L("Вікно розділено (⌘D)"))
    }
}

/// :tab [pwsh | zsh] — нова вкладка з потрібною оболонкою.
struct NewTabDirective: DirectiveExpression {
    let backend: BackendKind?

    @MainActor func interpret(_ context: any DirectiveContext) throws {
        let command: any TerminalCommand
        if let backend {
            command = NewShellTabCommand(backend, workspace: context.workspace)
        } else {
            command = NewTabCommand(workspace: context.workspace)
        }
        guard context.perform(command) else {
            throw DirectiveError(message: L("Не вдалося відкрити вкладку"))
        }
        context.print(command.title)
    }
}

/// :shell pwsh | zsh | sandbox | demo — замінити бекенд сесії (міст ЛР7).
struct ShellDirective: DirectiveExpression {
    let backend: BackendKind

    @MainActor func interpret(_ context: any DirectiveContext) throws {
        if context.pane.session.backendKind == backend {
            context.print(L("Уже працює: %@", backend.title))
            return
        }
        guard context.perform(SwitchBackendCommand(backend, pane: context.pane)) else {
            throw DirectiveError(message: L("Зараз не можна змінити оболонку"))
        }
        context.print(L("Оболонка: %@", backend.title))
    }
}

/// :attach [id] — під'єднати панель до сесії сервера (ЛР9): за початком ідентифікатора
/// або до останньої від'єднаної.
struct AttachDirective: DirectiveExpression {
    let selector: String?

    @MainActor func interpret(_ context: any DirectiveContext) throws {
        guard context.perform(AttachServerSessionCommand(selector: selector, pane: context.pane)) else {
            throw DirectiveError(message: L("Зараз не можна змінити оболонку"))
        }
        context.print(L("Під'єднання до сесії сервера %@…", selector ?? L("(остання від'єднана)")))
    }
}

/// :lang uk | en — мова інтерфейсу.
struct LanguageDirective: DirectiveExpression {
    let language: AppLanguage

    @MainActor func interpret(_ context: any DirectiveContext) throws {
        LanguageStore.shared.language = language
        context.print(L("Мова інтерфейсу: %@", language.nativeName))
    }
}

/// :clear — очистити екран (як ⌘K).
struct ClearDirective: DirectiveExpression {
    @MainActor func interpret(_ context: any DirectiveContext) throws {
        _ = context.perform(ClearScreenCommand(session: context.pane.session))
    }
}

/// :help — перелік вбудованих команд; :help Get-ChildItem — картка довідки з БД або довідка оболонки.
struct HelpDirective: DirectiveExpression {
    let topic: String?

    @MainActor func interpret(_ context: any DirectiveContext) throws {
        guard let topic else {
            context.print(L("Вбудовані команди PoshTerm:"))
            let width = (DirectiveParser.catalog.map(\.syntax.count).max() ?? 0) + 2
            for entry in DirectiveParser.catalog {
                context.print("  " + entry.syntax.padding(toLength: width, withPad: " ", startingAt: 0) + L(entry.summary))
            }
            return
        }
        if let card = context.helpCard(for: topic) {
            context.print("\(card.commandName) — \(card.summaryUk)")
            for example in card.examples { context.print("  " + example) }
            return
        }
        // Картки в БД немає — питаємо саму оболонку.
        switch context.pane.session.dialect {
        case .powershell:
            context.runInShell("Get-Help \(topic)")
        case .zsh:
            context.runInShell("man -P cat \(topic) | col -bx | head -n 60")
        }
        context.print(L("Картки в довідці PoshTerm немає — показую довідку оболонки"))
    }
}

/// :grid Get-Process — результат команди PowerShell таблицею з сортуванням і фільтром (заміна Out-GridView).
struct GridDirective: DirectiveExpression {
    let command: String

    @MainActor func interpret(_ context: any DirectiveContext) throws {
        guard context.pane.session.dialect == .powershell else {
            throw DirectiveError(message: L(":grid працює лише з PowerShell — перемкніть панель на pwsh"))
        }
        try context.showGrid(for: command)
        context.print(L("Таблиця відкриється, щойно PowerShell поверне об'єкти: %@", command))
    }
}

// MARK: - Розбір

/// Будує дерево виразів міні-мови. Помилки розбору знаходяться до виконання,
/// тому з `:theme dark; :font 999` не виконається жодна частина.
enum DirectiveParser {
    struct Entry {
        let syntax: String
        let summary: String
    }

    static let catalog: [Entry] = [
        Entry(syntax: ":theme dark|light|solarized", summary: "готова тема оформлення"),
        Entry(syntax: ":font 8…48", summary: "розмір шрифту"),
        Entry(syntax: ":size 120x40", summary: "розмір вікна в символах"),
        Entry(syntax: ":split", summary: "розділити вкладку"),
        Entry(syntax: ":tab [pwsh|zsh]", summary: "нова вкладка"),
        Entry(syntax: ":shell pwsh|zsh|sandbox|demo", summary: "змінити оболонку панелі"),
        Entry(syntax: ":shell server|server-zsh", summary: "виконувати команди на сервері poshterm-server"),
        Entry(syntax: ":attach [id]", summary: "під'єднатися до сесії сервера"),
        Entry(syntax: ":lang uk|en", summary: "мова інтерфейсу"),
        Entry(syntax: ":help [команда]", summary: "довідка"),
        Entry(syntax: ":clear", summary: "очистити екран"),
        Entry(syntax: ":grid <команда>", summary: "результат команди PowerShell таблицею (як Out-GridView)"),
    ]

    /// Рядок вводу — вбудована команда: «:» і одразу літера (`:theme`, але не `: > file` у zsh).
    static func isDirective(_ text: String) -> Bool {
        let trimmed = text.trimmingCharacters(in: .whitespaces)
        guard trimmed.hasPrefix(":"), let second = trimmed.dropFirst().first else { return false }
        return second.isLetter
    }

    static func parse(_ text: String) throws -> any DirectiveExpression {
        // :grid забирає весь решту рядка: у команді PowerShell можуть бути «;» і пробіли.
        let trimmed = text.trimmingCharacters(in: .whitespacesAndNewlines)
        if trimmed.lowercased() == ":grid" || trimmed.lowercased().hasPrefix(":grid ") {
            let command = trimmed.dropFirst(5).trimmingCharacters(in: .whitespaces)
            guard !command.isEmpty else {
                throw DirectiveError(message: L("Формат: :grid КОМАНДА, напр. :grid Get-Process"))
            }
            return GridDirective(command: command)
        }
        let parts = text.split(separator: ";")
            .map { $0.trimmingCharacters(in: .whitespacesAndNewlines) }
            .filter { !$0.isEmpty }
        guard !parts.isEmpty else { throw DirectiveError(message: L("Порожня команда")) }
        let expressions = try parts.map(parseDirective)
        return expressions.count == 1 ? expressions[0] : SequenceDirective(parts: expressions)
    }

    static func parseDirective(_ text: String) throws -> any DirectiveExpression {
        let words = text.split(whereSeparator: \.isWhitespace).map(String.init)
        guard var name = words.first else { throw DirectiveError(message: L("Порожня команда")) }
        if name.hasPrefix(":") { name.removeFirst() }
        let arguments = Array(words.dropFirst())
        let argument = arguments.first?.lowercased()

        func expectArguments(_ count: ClosedRange<Int>) throws {
            guard count.contains(arguments.count) else {
                throw DirectiveError(message: L("Неправильна кількість аргументів для :%@. Див. :help", name))
            }
        }

        switch name.lowercased() {
        case "theme":
            try expectArguments(1...1)
            guard let kind = ThemeKind(rawValue: argument ?? "") else {
                throw DirectiveError(message: L("Невідома тема «%@». Є: dark, light, solarized", arguments[0]))
            }
            return ThemeDirective(kind: kind)

        case "font":
            try expectArguments(1...1)
            guard let size = Int(arguments[0]), FontSizeDirective.range.contains(size) else {
                throw DirectiveError(message: L("Розмір шрифту — ціле число від 8 до 48"))
            }
            return FontSizeDirective(size: size)

        case "size":
            try expectArguments(1...1)
            let parts = argument?.split(separator: "x").compactMap { Int($0) } ?? []
            guard parts.count == 2, (40...400).contains(parts[0]), (10...200).contains(parts[1]) else {
                throw DirectiveError(message: L("Формат: :size КОЛОНКИxРЯДКИ, напр. :size 120x40 (40…400 × 10…200)"))
            }
            return WindowSizeDirective(columns: parts[0], rows: parts[1])

        case "split":
            try expectArguments(0...0)
            return SplitDirective()

        case "tab":
            try expectArguments(0...1)
            guard let argument else { return NewTabDirective(backend: nil) }
            guard let backend = backendKind(argument) else {
                throw DirectiveError(message: L("Невідома оболонка «%@». Є: pwsh, zsh, sandbox, demo, server, server-zsh", arguments[0]))
            }
            return NewTabDirective(backend: backend)

        case "shell":
            try expectArguments(1...1)
            guard let backend = backendKind(argument ?? "") else {
                throw DirectiveError(message: L("Невідома оболонка «%@». Є: pwsh, zsh, sandbox, demo, server, server-zsh", arguments[0]))
            }
            return ShellDirective(backend: backend)

        case "lang", "language":
            try expectArguments(1...1)
            guard let language = AppLanguage(rawValue: argument ?? "") else {
                throw DirectiveError(message: L("Невідома мова «%@». Є: uk, en", arguments[0]))
            }
            return LanguageDirective(language: language)

        case "help", "h", "?":
            try expectArguments(0...1)
            return HelpDirective(topic: arguments.first)

        case "clear", "cls":
            try expectArguments(0...0)
            return ClearDirective()

        case "attach":
            try expectArguments(0...1)
            return AttachDirective(selector: argument)

        default:
            throw DirectiveError(message: L("Невідома команда «:%@». Список команд: :help", name))
        }
    }

    static func backendKind(_ name: String) -> BackendKind? {
        switch name.lowercased() {
        case "pwsh", "powershell", "local": return .local
        case "zsh", "mac", "macos", "terminal": return .zsh
        case "sandbox": return .sandbox
        case "demo": return .demo
        case "server", "remote", "server-pwsh": return .remote
        case "server-zsh", "remote-zsh": return .remoteZsh
        default: return nil
        }
    }
}
