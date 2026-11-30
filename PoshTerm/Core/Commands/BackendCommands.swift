import Foundation

// Команди ЛР7 (патерн «Міст»): вони лише перемикають, з якою реалізацією працює абстракція.
// Завдяки ЛР5 ці дії одразу доступні з меню «Термінал», палітри ⇧⌘P і гарячих клавіш.

/// Замінити бекенд сесії активної панелі: локальний pwsh / пісочниця / демо (⌃⌥1…⌃⌥3).
/// Блоки виводу лишаються на місці; скасування повертає попередній бекенд.
@MainActor
final class SwitchBackendCommand: TerminalCommand {
    let category = CommandCategory.backend
    let kind: BackendKind
    private let pane: TerminalPane
    private var previous: BackendKind?

    init(_ kind: BackendKind, pane: TerminalPane) {
        self.kind = kind
        self.pane = pane
    }

    var id: String { "backend.\(kind.rawValue)" }
    var title: String { L("Бекенд: %@", kind.title) }
    var symbol: String { kind.symbol }

    var shortcut: CommandShortcut? {
        let index = BackendKind.allCases.firstIndex(of: kind) ?? 0
        return CommandShortcut(key: Character(String(index + 1)), modifiers: [.control, .option])
    }

    var isEnabled: Bool {
        pane.makeBackend != nil && pane.session.backendKind != kind && !pane.session.isExecuting
    }

    var isUndoable: Bool { previous != nil }

    func execute() {
        let before = pane.session.backendKind
        if pane.switchBackend(to: kind) { previous = before }
    }

    func undo() {
        if let previous { pane.switchBackend(to: previous) }
        previous = nil
    }
}

/// Нова приватна вкладка (⇧⌘N): сесія `PrivateSession` з бекендом за замовчуванням.
/// Скасування закриває її.
@MainActor
final class NewPrivateTabCommand: TerminalCommand {
    let id = "layout.newPrivateTab"
    var title: String { L("Нова приватна вкладка") }
    let symbol = "eye.slash"
    let category = CommandCategory.layout
    let shortcut: CommandShortcut? = CommandShortcut(key: "n", modifiers: [.command, .shift])

    private let workspace: WorkspaceModel
    private var opened: WorkspaceTab?

    init(workspace: WorkspaceModel) {
        self.workspace = workspace
    }

    var isEnabled: Bool { workspace.canOpenPrivateTab }
    var isUndoable: Bool { opened != nil }

    func execute() {
        opened = workspace.openPrivateTab()
    }

    func undo() {
        guard let opened, workspace.removeTab(id: opened.id) != nil else { return }
        opened.panes.forEach { $0.shutdown() }
        self.opened = nil
    }
}
