import Foundation
import PoshTermShared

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

/// ЛР9: під'єднати панель до сесії, що вже живе на сервері poshterm-server
/// (напр. після закриття вкладки посеред довгої команди). Скасування повертає попередній бекенд.
@MainActor
final class AttachServerSessionCommand: TerminalCommand {
    let category = CommandCategory.backend
    let selector: String?
    let shell: RemoteShell?
    private let pane: TerminalPane
    private var previous: BackendKind?

    /// - Parameter selector: початок ідентифікатора сесії; `nil` — остання від'єднана.
    init(selector: String?, shell: RemoteShell? = nil, pane: TerminalPane) {
        self.selector = selector
        self.shell = shell
        self.pane = pane
    }

    var id: String { "backend.attach" }
    var title: String {
        selector.map { L("Під'єднатися до сесії сервера %@", $0) } ?? L("Під'єднатися до сесії сервера")
    }
    let symbol = "arrow.triangle.branch"
    var shortcut: CommandShortcut? { nil }
    var isEnabled: Bool { !pane.session.isExecuting }
    var isUndoable: Bool { previous != nil }

    func execute() {
        let before = pane.session.backendKind
        let backend = RemoteServerBackend(attaching: selector, shell: shell)
        if pane.switchBackend(to: backend) { previous = before }
    }

    func undo() {
        if let previous { pane.switchBackend(to: previous) }
        previous = nil
    }
}

/// ЛР9: відкрити вікно зі списком сесій сервера (меню «Термінал», палітра ⇧⌘P, меню «Сервер» угорі вікна).
@MainActor
final class ShowServerSessionsCommand: TerminalCommand {
    let id = "backend.serverSessions"
    var title: String { L("Сесії сервера…") }
    let symbol = "list.bullet.rectangle"
    let category = CommandCategory.backend
    let shortcut: CommandShortcut? = CommandShortcut(key: "s", modifiers: [.control, .option])
    let isLogged = false

    private let center: CommandCenter

    init(center: CommandCenter) {
        self.center = center
    }

    func execute() {
        center.showsServerSessions = true
    }
}
