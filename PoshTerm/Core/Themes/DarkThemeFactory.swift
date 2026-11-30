import AppKit

/// Конкретна фабрика «Dark»: темно-сірий фон і яскраві кольори (як у Visual Studio Code).
/// Ці ж кольори записані в БД при першому запуску (міграція v1_seed).
struct DarkThemeFactory: ThemeFactory {
    let name = "Dark"

    func makeSyntaxScheme() -> any SyntaxScheme { DarkSyntaxScheme() }
    func makeBackground() -> any BackgroundStyle { DarkBackground() }
    func makeFont() -> TerminalFont { TerminalFont(name: "SF Mono", size: 13) }
    func makeCursor() -> any CursorStyle { DarkCursor() }
}

struct DarkSyntaxScheme: SyntaxScheme {
    func style(for kind: TokenKind) -> TokenStyle? {
        switch kind {
        case .cmdlet:    return TokenStyle("#4FC1FF", bold: true)
        case .parameter: return TokenStyle("#9CDCFE")
        case .string:    return TokenStyle("#CE9178")
        case .variable:  return TokenStyle("#4EC9B0")
        case .number:    return TokenStyle("#B5CEA8")
        case .comment:   return TokenStyle("#6A9955")
        case .operator:  return TokenStyle("#D4D4D4")
        case .keyword:   return TokenStyle("#C586C0", bold: true)
        }
    }

    var foreground: NSColor { .hex("#D4D4D4") }
    var error: NSColor { .hex("#F14C4C") }
    var success: NSColor { .hex("#23D18B") }
}

struct DarkBackground: BackgroundStyle {
    var color: NSColor { .hex("#1E1E1E") }
    let opacity = 1.0
    let appearance = NSAppearance.Name.darkAqua
}

struct DarkCursor: CursorStyle {
    var color: NSColor { .hex("#AEAFAD") }
    var selection: NSColor { .hex("#264F78") }
}
