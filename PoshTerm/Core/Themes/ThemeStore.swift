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
