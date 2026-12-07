import Foundation

/// Курсова: ⌘/ — показати або сховати панель довідки поточної панелі терміналу.
@MainActor
final class ToggleHelpPanelCommand: TerminalCommand {
    let id = "help.panel"
    var title: String { L("Панель довідки") }
    let symbol = "book"
    let category = CommandCategory.session
    let shortcut: CommandShortcut? = CommandShortcut(key: "/")

    private let pane: TerminalPane

    init(pane: TerminalPane) {
        self.pane = pane
    }

    func execute() {
        pane.showsHelp.toggle()
    }

    var isUndoable: Bool { true }

    func undo() {
        pane.showsHelp.toggle()
    }
}
