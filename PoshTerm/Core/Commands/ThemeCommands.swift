import Foundation

// Команда, одержувач якої — `ThemeStore` (ЛР6): застосувати готову тему,
// створену абстрактною фабрикою. Доступна з меню «Термінал», палітри ⇧⌘P і за ⌃⌘1…⌃⌘3.

/// Застосувати тему Dark / Light / Solarized. Скасування повертає попередній профіль
/// з усіма кольорами, навіть якщо їх налаштовували вручну.
@MainActor
final class ApplyThemeCommand: TerminalCommand {
    let category = CommandCategory.appearance
    let symbol = "paintpalette"

    private let kind: ThemeKind
    private let theme: ThemeStore
    private var previous: (profile: Profile, colors: [TokenKind: TokenColor])?

    init(_ kind: ThemeKind, theme: ThemeStore) {
        self.kind = kind
        self.theme = theme
    }

    var id: String { "appearance.theme.\(kind.rawValue)" }
    var title: String { L("Тема: %@", kind.title) }

    /// ⌃⌘1 … ⌃⌘3 — у порядку тем у налаштуваннях.
    var shortcut: CommandShortcut? {
        let index = ThemeKind.allCases.firstIndex(of: kind) ?? 0
        return CommandShortcut(key: Character(String(index + 1)), modifiers: [.command, .control])
    }

    /// Уже застосована тема в меню неактивна.
    var isEnabled: Bool { theme.matchingTheme != kind }
    var isUndoable: Bool { previous != nil }

    func execute() {
        let before = (profile: theme.profile, colors: theme.colors)
        if theme.apply(kind.factory) { previous = before }
    }

    func undo() {
        guard let previous else { return }
        theme.restore(profile: previous.profile, colors: previous.colors)
        self.previous = nil
    }
}
