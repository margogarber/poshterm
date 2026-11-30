import AppKit

/// Конкретна фабрика, що будує тему з профілю користувача в БД (таблиці `profile`
/// і `token_color`, ЛР2). Завдяки їй вікно терміналу малюється однаково — і з готовою
/// темою, і після ручних змін кольорів у налаштуваннях.
struct ProfileThemeFactory: ThemeFactory {
    let profile: Profile
    let colors: [TokenKind: TokenColor]

    var name: String { profile.name }

    private var backgroundColor: NSColor { NSColor(hex: profile.backgroundHex) ?? .black }

    func makeSyntaxScheme() -> any SyntaxScheme {
        ProfileSyntaxScheme(colors: colors, isDark: backgroundColor.isDark)
    }

    func makeBackground() -> any BackgroundStyle {
        ProfileBackground(color: backgroundColor, opacity: profile.opacity)
    }

    func makeFont() -> TerminalFont {
        TerminalFont(name: profile.fontName, size: profile.fontSize)
    }

    func makeCursor() -> any CursorStyle {
        ProfileCursor(isDark: backgroundColor.isDark)
    }
}

/// Кольори токенів — із БД; звичайний текст, помилка й успіх — під яскравість фону.
struct ProfileSyntaxScheme: SyntaxScheme {
    let colors: [TokenKind: TokenColor]
    let isDark: Bool

    func style(for kind: TokenKind) -> TokenStyle? {
        guard let token = colors[kind], let color = NSColor(hex: token.hex) else { return nil }
        return TokenStyle(color: color, bold: token.isBold)
    }

    var foreground: NSColor { .hex(isDark ? "#D4D4D4" : "#1F1F1F") }
    var error: NSColor { .hex(isDark ? "#F14C4C" : "#C42B1C") }
    var success: NSColor { .hex(isDark ? "#23D18B" : "#107C10") }
}

struct ProfileBackground: BackgroundStyle {
    let color: NSColor
    let opacity: Double
    var appearance: NSAppearance.Name { color.isDark ? .darkAqua : .aqua }
}

struct ProfileCursor: CursorStyle {
    let isDark: Bool
    var color: NSColor { .hex(isDark ? "#AEAFAD" : "#000000") }
    var selection: NSColor { .hex(isDark ? "#264F78" : "#ADD6FF") }
}
