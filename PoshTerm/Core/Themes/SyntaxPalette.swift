import AppKit

/// Готові до малювання шрифти й кольори — клієнт абстрактної фабрики тем (ЛР6).
/// Збирає всі продукти однієї фабрики в одне значення, яке отримують вікно терміналу,
/// область виводу, рядок вводу і перегляд у налаштуваннях. Від якої саме фабрики
/// (Dark, Light, Solarized чи профіль з БД) — палітрі байдуже.
struct SyntaxPalette {
    typealias Style = TokenStyle

    static let fontChoices = ["SF Mono", "Menlo", "Monaco", "Courier New", "Andale Mono"]

    let themeName: String
    var font: NSFont
    var boldFont: NSFont
    var smallFont: NSFont
    var background: NSColor
    var opacity: Double
    var appearance: NSAppearance.Name
    var foreground: NSColor
    var error: NSColor
    var success: NSColor
    var cursor: NSColor
    var selection: NSColor
    var styles: [TokenKind: Style]

    init(factory: any ThemeFactory) {
        let scheme = factory.makeSyntaxScheme()
        let backgroundStyle = factory.makeBackground()
        let terminalFont = factory.makeFont()
        let cursorStyle = factory.makeCursor()

        themeName = factory.name
        font = terminalFont.regular
        boldFont = terminalFont.bold
        smallFont = terminalFont.small
        background = backgroundStyle.color
        opacity = backgroundStyle.opacity
        appearance = backgroundStyle.appearance
        foreground = scheme.foreground
        error = scheme.error
        success = scheme.success
        cursor = cursorStyle.color
        selection = cursorStyle.selection
        var styles: [TokenKind: Style] = [:]
        for kind in TokenKind.allCases {
            styles[kind] = scheme.style(for: kind)
        }
        self.styles = styles
    }

    /// Профіль і кольори з БД — через `ProfileThemeFactory`.
    init(profile: Profile, colors: [TokenKind: TokenColor]) {
        self.init(factory: ProfileThemeFactory(profile: profile, colors: colors))
    }

    var isDark: Bool { background.isDark }
    var dimmed: NSColor { foreground.withAlphaComponent(0.55) }

    func attributes(for kind: TokenKind?) -> [NSAttributedString.Key: Any] {
        guard let kind, let style = styles[kind] else {
            return [.font: font, .foregroundColor: foreground]
        }
        return [.font: style.bold ? boldFont : font, .foregroundColor: style.color]
    }

    /// «SF Mono» на macOS — системний моноширинний шрифт, за назвою його не знайти.
    static func font(named name: String, size: Double) -> NSFont {
        let size = CGFloat(size)
        if name == "SF Mono" { return .monospacedSystemFont(ofSize: size, weight: .regular) }
        return NSFont(name: name, size: size) ?? .monospacedSystemFont(ofSize: size, weight: .regular)
    }

    static func bold(_ font: NSFont) -> NSFont {
        let descriptor = font.fontDescriptor.withSymbolicTraits(.bold)
        return NSFont(descriptor: descriptor, size: font.pointSize) ?? font
    }
}
