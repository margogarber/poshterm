import AppKit

// Лабораторна робота 6 — патерн «Абстрактна фабрика» (Abstract Factory).
//
// Тема оформлення — це сімейство узгоджених об'єктів: кольори синтаксису, фон вікна,
// шрифт і курсор. Їх не можна змішувати: кольори темної теми на світлому фоні дають
// контраст 1,5 : 1 і текст стає нечитабельним. Тому всі об'єкти теми створює одна фабрика.
//
//   AbstractFactory   → протокол `ThemeFactory`
//   ConcreteFactory   → `DarkThemeFactory`, `LightThemeFactory`, `SolarizedThemeFactory`,
//                       `ProfileThemeFactory` (тема з профілю користувача в БД, ЛР2)
//   AbstractProduct   → протоколи `SyntaxScheme`, `BackgroundStyle`, `CursorStyle`
//                       і значення `TerminalFont`
//   ConcreteProduct   → `DarkSyntaxScheme`, `LightBackground`, `SolarizedCursor`, …
//   Client            → `SyntaxPalette` (з неї малюють вікно, вивід і рядок вводу),
//                       `ThemeStore.apply(_:)`, вкладка «Теми» в налаштуваннях
//
// Клієнт знає лише протоколи: щоб додати нову тему, досить написати ще одну фабрику
// з трьома продуктами — жодного рядка у вікні терміналу чи налаштуваннях змінювати не треба.
// У Swift роль абстрактного класу з посібника виконує протокол (protocol).

// MARK: - Абстрактні продукти

/// Колір і насиченість одного типу токена PowerShell.
struct TokenStyle: Equatable {
    var color: NSColor
    var bold: Bool

    init(_ hex: String, bold: Bool = false) {
        self.color = .hex(hex)
        self.bold = bold
    }

    init(color: NSColor, bold: Bool) {
        self.color = color
        self.bold = bold
    }
}

/// Продукт A — кольори тексту: токени синтаксису, звичайний текст, помилка, успіх.
protocol SyntaxScheme {
    /// `nil` — токен малюється звичайним кольором тексту.
    func style(for kind: TokenKind) -> TokenStyle?
    var foreground: NSColor { get }
    var error: NSColor { get }
    var success: NSColor { get }
}

/// Продукт B — фон вікна і світла / темна системна оболонка (рядок вкладок, панель інструментів).
protocol BackgroundStyle {
    var color: NSColor { get }
    var opacity: Double { get }
    var appearance: NSAppearance.Name { get }
}

/// Продукт C — курсор рядка вводу і колір виділення тексту.
protocol CursorStyle {
    var color: NSColor { get }
    var selection: NSColor { get }
}

/// Продукт D — моноширинний шрифт терміналу (звичайний, жирний і дрібний для службових рядків).
struct TerminalFont: Equatable {
    var name: String
    var size: Double

    var regular: NSFont { SyntaxPalette.font(named: name, size: size) }
    var bold: NSFont { SyntaxPalette.bold(regular) }
    var small: NSFont { SyntaxPalette.font(named: name, size: max(size - 2, 9)) }
}

// MARK: - Абстрактна фабрика

/// Створює всі об'єкти однієї теми. Кожна конкретна фабрика гарантує, що продукти
/// між собою узгоджені (перевіряється тестами `ThemeFactoryTests`).
protocol ThemeFactory {
    var name: String { get }
    func makeSyntaxScheme() -> any SyntaxScheme
    func makeBackground() -> any BackgroundStyle
    func makeFont() -> TerminalFont
    func makeCursor() -> any CursorStyle
}

/// Готові теми застосунку. Нова тема = новий case + нова фабрика.
enum ThemeKind: String, CaseIterable, Identifiable {
    case dark, light, solarized

    var id: String { rawValue }

    var factory: any ThemeFactory {
        switch self {
        case .dark:      return DarkThemeFactory()
        case .light:     return LightThemeFactory()
        case .solarized: return SolarizedThemeFactory()
        }
    }

    var title: String { factory.name }

    var subtitle: String {
        switch self {
        case .dark:      return L("темний фон, яскраві кольори")
        case .light:     return L("білий фон для світлого дня")
        case .solarized: return L("м'які кольори, менше втомлює очі")
        }
    }

    /// Яка з готових тем збігається з профілем (фон, шрифт і всі кольори токенів).
    static func matching(profile: Profile, colors: [TokenKind: TokenColor]) -> ThemeKind? {
        allCases.first { kind in
            let applied = kind.factory.apply(to: profile, existing: colors)
            return applied.profile.backgroundHex == profile.backgroundHex
                && applied.profile.fontName == profile.fontName
                && TokenKind.allCases.allSatisfy { token in
                    applied.colors[token]?.hex == colors[token]?.hex
                        && applied.colors[token]?.isBold == colors[token]?.isBold
                }
        }
    }
}

// MARK: - Клієнтський код: перенести тему в профіль БД

extension ThemeFactory {
    /// Записує продукти фабрики в профіль: шрифт, фон, кольори токенів.
    /// Назва профілю, прозорість і розмір вікна (колонки × рядки) лишаються користувацькими.
    /// - Parameter existing: поточні записи `token_color` — їхні id зберігаються, тож
    ///   `ThemeStore.save` оновлює рядки, а не вставляє нові.
    func apply(to profile: Profile,
               existing: [TokenKind: TokenColor] = [:]) -> (profile: Profile, colors: [TokenKind: TokenColor]) {
        let scheme = makeSyntaxScheme()
        let font = makeFont()
        var result = profile
        result.fontName = font.name
        result.fontSize = font.size
        result.backgroundHex = makeBackground().color.hexString

        var colors: [TokenKind: TokenColor] = [:]
        for kind in TokenKind.allCases {
            let style = scheme.style(for: kind) ?? TokenStyle(color: scheme.foreground, bold: false)
            var token = existing[kind]
                ?? TokenColor(profileId: profile.id ?? 0, tokenKind: kind, hex: "#000000")
            token.hex = style.color.hexString
            token.isBold = style.bold
            colors[kind] = token
        }
        return (result, colors)
    }
}

extension NSColor {
    /// Колір із перевіреного рядка "#RRGGBB" у коді тем (помилка в рядку — пурпурний, щоб її було видно).
    static func hex(_ value: String) -> NSColor {
        NSColor(hex: value) ?? .magenta
    }
}
