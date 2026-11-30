import AppKit
import XCTest
@testable import PoshTerm

/// Патерн «Абстрактна фабрика»: кожна фабрика створює узгоджене сімейство об'єктів теми,
/// клієнт (палітра, сховище теми, команди) працює лише через протокол `ThemeFactory`.
final class ThemeFactoryTests: XCTestCase {
    private let factories: [any ThemeFactory] = [DarkThemeFactory(), LightThemeFactory(), SolarizedThemeFactory()]

    /// Головна вимога сімейства: кожен колір тексту читається на фоні своєї ж теми.
    func testEveryFactoryProducesReadableFamily() {
        for factory in factories {
            let scheme = factory.makeSyntaxScheme()
            let background = factory.makeBackground().color
            for kind in TokenKind.allCases {
                let style = scheme.style(for: kind)
                XCTAssertNotNil(style, "\(factory.name): немає кольору для \(kind)")
                let ratio = NSColor.contrastRatio(style!.color, background)
                XCTAssertGreaterThanOrEqual(ratio, 3, "\(factory.name): \(kind) має контраст \(ratio)")
            }
            XCTAssertGreaterThanOrEqual(NSColor.contrastRatio(scheme.foreground, background), 4.5, factory.name)
            XCTAssertGreaterThanOrEqual(NSColor.contrastRatio(factory.makeCursor().color, background), 3, factory.name)
        }
    }

    /// Чому сімейства не можна змішувати: кольори Dark на фоні Light майже не видно.
    func testMixingFamiliesBreaksContrast() {
        let darkText = DarkThemeFactory().makeSyntaxScheme().foreground
        let lightBackground = LightThemeFactory().makeBackground().color
        XCTAssertLessThan(NSColor.contrastRatio(darkText, lightBackground), 2)
    }

    func testBackgroundMatchesSystemAppearance() {
        XCTAssertEqual(DarkThemeFactory().makeBackground().appearance, .darkAqua)
        XCTAssertEqual(LightThemeFactory().makeBackground().appearance, .aqua)
        XCTAssertEqual(SolarizedThemeFactory().makeBackground().appearance, .darkAqua)
        for factory in factories {
            let background = factory.makeBackground()
            XCTAssertEqual(background.color.isDark, background.appearance == .darkAqua, factory.name)
        }
    }

    /// Клієнт `SyntaxPalette` отримує все від однієї фабрики й не знає, від якої саме.
    func testPaletteIsBuiltFromFactoryProducts() {
        let palette = SyntaxPalette(factory: SolarizedThemeFactory())
        XCTAssertEqual(palette.themeName, "Solarized")
        XCTAssertEqual(palette.background.hexString, "#002B36")
        XCTAssertEqual(palette.styles[.cmdlet]?.color.hexString, "#268BD2")
        XCTAssertEqual(palette.styles[.cmdlet]?.bold, true)
        XCTAssertEqual(palette.cursor.hexString, "#93A1A1")
        XCTAssertEqual(palette.font.fontName, NSFont(name: "Monaco", size: 13)?.fontName)
        XCTAssertTrue(palette.isDark)
    }

    /// Початкові кольори в БД (міграція v1_seed) — це тема Dark.
    func testSeededProfileMatchesDarkTheme() throws {
        let repository = SQLiteProfileRepository(try AppDatabase.inMemory())
        let profile = try repository.defaultProfile()
        let colors = Dictionary(uniqueKeysWithValues: try repository.colors(forProfile: profile.id!).map { ($0.tokenKind, $0) })
        XCTAssertEqual(ThemeKind.matching(profile: profile, colors: colors), .dark)

        let fromProfile = SyntaxPalette(factory: ProfileThemeFactory(profile: profile, colors: colors))
        let dark = SyntaxPalette(factory: DarkThemeFactory())
        for kind in TokenKind.allCases {
            XCTAssertEqual(fromProfile.styles[kind]?.color.hexString, dark.styles[kind]?.color.hexString, "\(kind)")
        }
        XCTAssertEqual(fromProfile.background.hexString, dark.background.hexString)
    }

    /// Тема переноситься в профіль, але розмір вікна, прозорість і id записів лишаються.
    func testApplyKeepsUserWindowSettingsAndRowIds() throws {
        let repository = SQLiteProfileRepository(try AppDatabase.inMemory())
        var profile = try repository.defaultProfile()
        profile.columns = 150
        profile.opacity = 0.8
        let colors = Dictionary(uniqueKeysWithValues: try repository.colors(forProfile: profile.id!).map { ($0.tokenKind, $0) })

        let applied = LightThemeFactory().apply(to: profile, existing: colors)
        XCTAssertEqual(applied.profile.backgroundHex, "#FFFFFF")
        XCTAssertEqual(applied.profile.fontName, "Menlo")
        XCTAssertEqual(applied.profile.columns, 150)
        XCTAssertEqual(applied.profile.opacity, 0.8)
        XCTAssertEqual(applied.colors[.string]?.hex, "#A31515")
        XCTAssertEqual(applied.colors[.string]?.id, colors[.string]?.id)
        XCTAssertEqual(ThemeKind.matching(profile: applied.profile, colors: applied.colors), .light)
    }

    /// Готову тему збережено в БД: після перечитування профіль усе ще Solarized.
    @MainActor
    func testThemeStoreAppliesAndPersistsTheme() throws {
        let database = try AppDatabase.inMemory()
        let store = ThemeStore(repository: SQLiteProfileRepository(database))
        XCTAssertEqual(store.matchingTheme, .dark)

        XCTAssertTrue(store.apply(SolarizedThemeFactory()))
        XCTAssertEqual(store.matchingTheme, .solarized)
        XCTAssertEqual(store.palette.background.hexString, "#002B36")

        let reopened = ThemeStore(repository: SQLiteProfileRepository(database))
        XCTAssertEqual(reopened.matchingTheme, .solarized)
        let count = try database.dbWriter.read { try TokenColor.fetchCount($0) }
        XCTAssertEqual(count, TokenKind.allCases.count, "кольори оновлено, а не вставлено вдруге")
    }

    /// Команда «Тема: Light» з палітри ⇧⌘P застосовує тему і скасовується ⌥⌘Z.
    @MainActor
    func testApplyThemeCommandIsUndoable() throws {
        let store = ThemeStore(repository: SQLiteProfileRepository(try AppDatabase.inMemory()))
        let history = SQLiteHistoryRepository(try AppDatabase.inMemory())
        let workspace = WorkspaceModel { directory in
            let session = InteractiveSession(history: history, directory: directory ?? NSTemporaryDirectory(), backend: LocalPwshBackend(pwshURL: nil))
            return TerminalPane(dispatcher: CommandDispatcher(session: session, assistant: StubAssistant()))
        }
        let center = CommandCenter(workspace: workspace, theme: store)

        XCTAssertEqual(center.command(id: "appearance.theme.light")?.shortcut?.symbol, "⌃⌘2")
        XCTAssertEqual(center.command(id: "appearance.theme.dark")?.isEnabled, false, "уже застосована тема неактивна")

        XCTAssertTrue(center.perform(id: "appearance.theme.light"))
        XCTAssertEqual(store.matchingTheme, .light)
        XCTAssertEqual(center.invoker.undoTitle, "Тема: Light")

        XCTAssertTrue(center.invoker.undoLast())
        XCTAssertEqual(store.matchingTheme, .dark)
        XCTAssertEqual(store.palette.background.hexString, "#1E1E1E")
        workspace.shutdownAll()
    }
}
