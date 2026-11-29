import Foundation

// Конкретні команди, одержувач яких — `WorkspaceModel` (вкладки і панелі вікна).
// Пункт ТЗ «Кілька терміналів: вкладки та розділення вікна (split)».

/// Нова вкладка в папці активної панелі (⌘T). Скасування закриває її.
@MainActor
final class NewTabCommand: TerminalCommand {
    let id = "layout.newTab"
    let title = "Нова вкладка"
    let symbol = "plus.square.on.square"
    let category = CommandCategory.layout
    let shortcut: CommandShortcut? = CommandShortcut(key: "t")

    private let workspace: WorkspaceModel
    private var opened: WorkspaceTab?

    init(workspace: WorkspaceModel) {
        self.workspace = workspace
    }

    var isUndoable: Bool { opened != nil }

    func execute() {
        opened = workspace.openTab()
    }

    func undo() {
        guard let opened, workspace.removeTab(id: opened.id) != nil else { return }
        opened.panes.forEach { $0.shutdown() }
        self.opened = nil
    }
}

/// Розділити вкладку на дві панелі (⌘D). Скасування прибирає нову панель.
@MainActor
final class SplitPaneCommand: TerminalCommand {
    let id = "layout.split"
    let title = "Розділити вікно"
    let symbol = "rectangle.split.2x1"
    let category = CommandCategory.layout
    let shortcut: CommandShortcut? = CommandShortcut(key: "d")

    private let workspace: WorkspaceModel
    private var created: TerminalPane?

    init(workspace: WorkspaceModel) {
        self.workspace = workspace
    }

    var isEnabled: Bool { workspace.canSplit }
    var isUndoable: Bool { created != nil }

    func execute() {
        created = workspace.split()
    }

    func undo() {
        guard let created, workspace.removePane(id: created.id) != nil else { return }
        created.shutdown()
        self.created = nil
    }
}

/// Закрити активну панель (⇧⌘W); остання панель вкладки закриває вкладку.
///
/// Команда тримає закриту панель разом із живим процесом pwsh, тому «Скасувати»
/// повертає її з усім виводом, папкою і змінними. Процес завершується лише тоді,
/// коли команда випадає з журналу скасування (`discard()`).
@MainActor
final class ClosePaneCommand: TerminalCommand {
    let id = "layout.closePane"
    let title = "Закрити панель"
    let symbol = "xmark.square"
    let category = CommandCategory.layout
    let shortcut: CommandShortcut? = CommandShortcut(key: "w", modifiers: [.command, .shift])

    private let workspace: WorkspaceModel
    private let target: TerminalPane?
    private var closed: (pane: TerminalPane, location: ClosedPaneLocation)?

    /// - Parameter pane: яку панель закрити; `nil` — активну на момент виконання.
    init(workspace: WorkspaceModel, pane: TerminalPane? = nil) {
        self.workspace = workspace
        self.target = pane
    }

    var isEnabled: Bool { workspace.canClosePane }
    var isUndoable: Bool { closed != nil }

    func execute() {
        let pane = target ?? workspace.activePane
        guard let location = workspace.removePane(id: pane.id) else { return }
        closed = (pane, location)
    }

    func undo() {
        guard let closed else { return }
        workspace.restorePane(closed.pane, at: closed.location)
        self.closed = nil
    }

    func discard() {
        closed?.pane.shutdown()
        closed = nil
    }
}

/// Перейти до іншої панелі розділеної вкладки (⌘]).
@MainActor
final class FocusNextPaneCommand: TerminalCommand {
    let id = "layout.focusNext"
    let title = "Інша панель"
    let symbol = "arrow.left.arrow.right.square"
    let category = CommandCategory.layout
    let shortcut: CommandShortcut? = CommandShortcut(key: "]")

    private let workspace: WorkspaceModel

    init(workspace: WorkspaceModel) {
        self.workspace = workspace
    }

    var isEnabled: Bool { workspace.selectedTab.isSplit }

    func execute() {
        workspace.focusNextPane()
    }
}

/// Наступна (⇧⌘]) або попередня (⇧⌘[) вкладка.
@MainActor
final class SelectTabCommand: TerminalCommand {
    let category = CommandCategory.layout
    let offset: Int
    private let workspace: WorkspaceModel

    init(offset: Int, workspace: WorkspaceModel) {
        self.offset = offset
        self.workspace = workspace
    }

    var id: String { offset > 0 ? "layout.nextTab" : "layout.previousTab" }
    var title: String { offset > 0 ? "Наступна вкладка" : "Попередня вкладка" }
    var symbol: String { offset > 0 ? "chevron.right.square" : "chevron.left.square" }
    var shortcut: CommandShortcut? { CommandShortcut(key: offset > 0 ? "]" : "[", modifiers: [.command, .shift]) }
    var isEnabled: Bool { workspace.tabs.count > 1 }

    func execute() {
        workspace.selectTab(offset: offset)
    }
}

/// Закрити вкладку цілком (хрестик на вкладці). Скасування повертає її з усіма панелями.
@MainActor
final class CloseTabCommand: TerminalCommand {
    let id = "layout.closeTab"
    let title = "Закрити вкладку"
    let symbol = "xmark"
    let category = CommandCategory.layout

    private let workspace: WorkspaceModel
    private let tabID: UUID
    private var closed: (tab: WorkspaceTab, index: Int)?

    init(workspace: WorkspaceModel, tabID: UUID) {
        self.workspace = workspace
        self.tabID = tabID
    }

    var isEnabled: Bool { workspace.tabs.count > 1 }
    var isUndoable: Bool { closed != nil }

    func execute() {
        closed = workspace.removeTab(id: tabID)
    }

    func undo() {
        guard let closed else { return }
        workspace.insertTab(closed.tab, at: closed.index)
        self.closed = nil
    }

    func discard() {
        closed?.tab.panes.forEach { $0.shutdown() }
        closed = nil
    }
}
