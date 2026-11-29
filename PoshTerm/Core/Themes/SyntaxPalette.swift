import AppKit

/// Готові до малювання шрифти й кольори, зібрані з профілю і кольорів токенів з БД.
struct SyntaxPalette {
    struct Style {
        var color: NSColor
        var bold: Bool
    }

    static let fontChoices = ["SF Mono", "Menlo", "Monaco", "Courier New", "Andale Mono"]

    var font: NSFont
    var boldFont: NSFont
    var smallFont: NSFont
    var background: NSColor
    var foreground: NSColor
    var styles: [TokenKind: Style]

    init(profile: Profile, colors: [TokenKind: TokenColor]) {
        font = Self.font(named: profile.fontName, size: profile.fontSize)
        boldFont = Self.bold(font)
        smallFont = Self.font(named: profile.fontName, size: max(profile.fontSize - 2, 9))
        background = NSColor(hex: profile.backgroundHex) ?? .black
        foreground = NSColor(hex: background.isDark ? "#D4D4D4" : "#1F1F1F") ?? .textColor
        var styles: [TokenKind: Style] = [:]
        for kind in TokenKind.allCases {
            if let token = colors[kind], let color = NSColor(hex: token.hex) {
                styles[kind] = Style(color: color, bold: token.isBold)
            }
        }
        self.styles = styles
    }

    var isDark: Bool { background.isDark }
    var dimmed: NSColor { foreground.withAlphaComponent(0.55) }
    var error: NSColor { NSColor(hex: isDark ? "#F14C4C" : "#C42B1C") ?? .systemRed }
    var success: NSColor { NSColor(hex: isDark ? "#23D18B" : "#107C10") ?? .systemGreen }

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
