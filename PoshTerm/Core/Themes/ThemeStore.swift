import Foundation
import Combine

/// Поточне оформлення: профіль за замовчуванням і кольори токенів з БД.
/// Одне сховище на весь застосунок — після «Зберегти» в налаштуваннях
/// перемальовуються всі відкриті вікна терміналу.
@MainActor
final class ThemeStore: ObservableObject {
    @Published private(set) var profile: Profile
    @Published private(set) var colors: [TokenKind: TokenColor]
    @Published private(set) var palette: SyntaxPalette
    /// Збільшується після кожного завантаження з БД — сигнал для вікон застосувати розмір і фон.
    @Published private(set) var revision = 0
    @Published private(set) var lastError: String?

    private let repository: any ProfileRepository

    init(repository: any ProfileRepository) {
        self.repository = repository
        let fallback = Profile(name: "Dark", isDefault: true)
        profile = fallback
        colors = [:]
        palette = SyntaxPalette(profile: fallback, colors: [:])
        reload()
    }

    /// Вибірка з БД: SELECT profile WHERE is_default = 1 і його token_color.
    func reload() {
        do {
            let profile = try repository.defaultProfile()
            let list = try repository.colors(forProfile: profile.id ?? -1)
            let colors = Dictionary(list.map { ($0.tokenKind, $0) }, uniquingKeysWith: { _, latest in latest })
            self.profile = profile
            self.colors = colors
            palette = SyntaxPalette(profile: profile, colors: colors)
            lastError = nil
            revision += 1
        } catch {
            lastError = "Не вдалося завантажити профіль: \(error.localizedDescription)"
        }
    }

    /// Фабрика поточної теми (клієнтам, яким потрібні окремі продукти, а не вся палітра).
    var factory: any ThemeFactory { ProfileThemeFactory(profile: profile, colors: colors) }

    /// Готова тема, з якою збігається поточний профіль (або `nil`, якщо кольори змінено вручну).
    var matchingTheme: ThemeKind? { ThemeKind.matching(profile: profile, colors: colors) }

    /// Застосувати готову тему (ЛР6): продукти фабрики записуються в профіль за замовчуванням,
    /// тож тема переживає перезапуск, а всі відкриті вікна перемальовуються.
    @discardableResult
    func apply(_ factory: any ThemeFactory) -> Bool {
        let applied = factory.apply(to: profile, existing: colors)
        return restore(profile: applied.profile, colors: applied.colors)
    }

    /// Записати профіль і кольори без винятку назовні (для команд і їхнього скасування).
    @discardableResult
    func restore(profile: Profile, colors: [TokenKind: TokenColor]) -> Bool {
        do {
            try save(profile: profile, colors: colors)
            return true
        } catch {
            lastError = "Не вдалося зберегти тему: \(error.localizedDescription)"
            return false
        }
    }

    /// Збереження в БД: UPDATE profile і UPSERT token_color, потім повторна вибірка.
    func save(profile draft: Profile, colors draftColors: [TokenKind: TokenColor]) throws {
        var stored = draft
        try repository.save(&stored)
        for var color in draftColors.values {
            if let id = stored.id { color.profileId = id }
            try repository.saveColor(&color)
        }
        reload()
    }
}
