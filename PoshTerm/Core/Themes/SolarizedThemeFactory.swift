import AppKit

/// Конкретна фабрика «Solarized Dark» (палітра Ітана Шуновера): темно-синій фон
/// і приглушені акцентні кольори, які менше втомлюють очі за довгої роботи.
struct SolarizedThemeFactory: ThemeFactory {
    let name = "Solarized"

    func makeSyntaxScheme() -> any SyntaxScheme { SolarizedSyntaxScheme() }
    func makeBackground() -> any BackgroundStyle { SolarizedBackground() }
    func makeFont() -> TerminalFont { TerminalFont(name: "Monaco", size: 13) }
    func makeCursor() -> any CursorStyle { SolarizedCursor() }
}

struct SolarizedSyntaxScheme: SyntaxScheme {
    func style(for kind: TokenKind) -> TokenStyle? {
        switch kind {
        case .cmdlet:    return TokenStyle("#268BD2", bold: true)   // blue
        case .parameter: return TokenStyle("#6C71C4")               // violet
        case .string:    return TokenStyle("#2AA198")               // cyan
        case .variable:  return TokenStyle("#B58900")               // yellow
        case .number:    return TokenStyle("#D33682")               // magenta
        case .comment:   return TokenStyle("#839496")               // base0
        case .operator:  return TokenStyle("#93A1A1")               // base1
        case .keyword:   return TokenStyle("#859900", bold: true)   // green
        }
    }

    var foreground: NSColor { .hex("#93A1A1") }
    var error: NSColor { .hex("#DC322F") }
    var success: NSColor { .hex("#859900") }
}

struct SolarizedBackground: BackgroundStyle {
    var color: NSColor { .hex("#002B36") }   // base03
    let opacity = 1.0
    let appearance = NSAppearance.Name.darkAqua
}

struct SolarizedCursor: CursorStyle {
    var color: NSColor { .hex("#93A1A1") }
    var selection: NSColor { .hex("#073642") } // base02
}
