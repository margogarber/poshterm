import AppKit

/// Конкретна фабрика «Light»: білий фон і темні насичені кольори.
/// Розв'язує скаргу «нечитабельні кольори на світлому фоні»: кожен колір має контраст
/// з білим не менше 4,5 : 1 (WCAG AA), а не просто «темна тема з білим фоном».
struct LightThemeFactory: ThemeFactory {
    let name = "Light"

    func makeSyntaxScheme() -> any SyntaxScheme { LightSyntaxScheme() }
    func makeBackground() -> any BackgroundStyle { LightBackground() }
    func makeFont() -> TerminalFont { TerminalFont(name: "Menlo", size: 13) }
    func makeCursor() -> any CursorStyle { LightCursor() }
}

struct LightSyntaxScheme: SyntaxScheme {
    func style(for kind: TokenKind) -> TokenStyle? {
        switch kind {
        case .cmdlet:    return TokenStyle("#795E26", bold: true)
        case .parameter: return TokenStyle("#0451A5")
        case .string:    return TokenStyle("#A31515")
        case .variable:  return TokenStyle("#001080")
        case .number:    return TokenStyle("#098658")
        case .comment:   return TokenStyle("#008000")
        case .operator:  return TokenStyle("#000000")
        case .keyword:   return TokenStyle("#AF00DB", bold: true)
        }
    }

    var foreground: NSColor { .hex("#1F1F1F") }
    var error: NSColor { .hex("#C42B1C") }
    var success: NSColor { .hex("#107C10") }
}

struct LightBackground: BackgroundStyle {
    var color: NSColor { .hex("#FFFFFF") }
    let opacity = 1.0
    let appearance = NSAppearance.Name.aqua
}

struct LightCursor: CursorStyle {
    var color: NSColor { .hex("#000000") }
    var selection: NSColor { .hex("#ADD6FF") }
}
