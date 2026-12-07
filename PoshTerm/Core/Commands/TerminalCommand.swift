import SwiftUI

// Лабораторна робота 5 — патерн «Команда» (Command).
//
// Кожна дія терміналу (виконати рядок, очистити екран, нова вкладка, split, закрити панель,
// повторити команду з історії…) — окремий об'єкт зі спільним інтерфейсом `TerminalCommand`.
// Команда лише зберігає посилання на одержувача (Receiver: `WorkspaceModel`, `TerminalSession`,
// `CommandDispatcher`) і дані для скасування, а саму роботу виконує одержувач.
// Ініціатор (Invoker) `CommandInvoker` викликає `execute()`, веде журнал і стек скасування,
// а клієнт `CommandCenter` створює команди. Тому одна й та сама команда доступна з меню,
// кнопки на панелі, гарячої клавіші та палітри ⇧⌘P без дублювання коду.
// У Swift роль інтерфейсу з посібника виконує протокол (protocol).

/// Гаряча клавіша команди: однакова в меню, на кнопці й у палітрі.
struct CommandShortcut: Equatable {
    var key: Character
    var modifiers: EventModifiers = .command

    /// «↑» і «↓» — стрілки (курсова: перехід між блоками виводу ⌘↑ / ⌘↓).
    var keyEquivalent: KeyEquivalent {
        switch key {
        case "↑": return .upArrow
        case "↓": return .downArrow
        default: return KeyEquivalent(key)
        }
    }

    /// Позначення в стилі macOS: «⇧⌘P».
    var symbol: String {
        var text = ""
        if modifiers.contains(.control) { text += "⌃" }
        if modifiers.contains(.option) { text += "⌥" }
        if modifiers.contains(.shift) { text += "⇧" }
        if modifiers.contains(.command) { text += "⌘" }
        return text + String(key).uppercased()
    }

    static func == (lhs: CommandShortcut, rhs: CommandShortcut) -> Bool {
        lhs.key == rhs.key && lhs.modifiers.rawValue == rhs.modifiers.rawValue
    }
}

/// Розділ меню «Термінал» і палітри команд.
enum CommandCategory: String, CaseIterable {
    case session = "Сесія"
    case layout = "Вкладки і панелі"
    case mode = "Режим виконання"
    case backend = "Бекенд сесії"
    case history = "Історія і журнал"
    case appearance = "Оформлення"

    /// Назва поточною мовою (ЛР8); українська назва — ключ перекладу.
    var title: String { L(rawValue) }
}

/// Спільний інтерфейс усіх команд терміналу (Command з посібника).
@MainActor
protocol TerminalCommand: AnyObject {
    /// Стабільний ідентифікатор: за ним меню, палітра й тести знаходять команду.
    var id: String { get }
    var title: String { get }
    /// Значок SF Symbols для палітри й кнопок.
    var symbol: String { get }
    var category: CommandCategory { get }
    var shortcut: CommandShortcut? { get }

    /// «Застосовність» команди (IsEnabled з посібника): вимикає пункт меню і кнопку.
    var isEnabled: Bool { get }

    /// Передає запит одержувачу.
    func execute()

    /// Чи можна скасувати саме це виконання (перевіряється після `execute()`).
    var isUndoable: Bool { get }
    func undo()

    /// Команда назавжди вийшла з журналу скасування: звільнити ресурси (напр. процес pwsh).
    func discard()

    /// Чи писати виконання в журнал (службові «Скасувати» і «Палітра» — ні).
    var isLogged: Bool { get }
}

extension TerminalCommand {
    var symbol: String { "command" }
    var shortcut: CommandShortcut? { nil }
    var isEnabled: Bool { true }
    var isUndoable: Bool { false }
    func undo() {}
    func discard() {}
    var isLogged: Bool { true }
}
