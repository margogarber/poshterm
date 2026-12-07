import AppKit

// Курсова — блоки виводу, як у Warp: перехід між командами, копіювання виводу, фільтр помилок.
// Кожна дія — ще одна команда ЛР5, тож вона одразу є в меню «Термінал», палітрі ⇧⌘P і на гарячій клавіші.

/// ⌘↑ / ⌘↓ — до попереднього або наступного блоку команди.
@MainActor
final class MoveBlockFocusCommand: TerminalCommand {
    let step: Int
    private let pane: TerminalPane

    init(step: Int, pane: TerminalPane) {
        self.step = step
        self.pane = pane
    }

    var id: String { step < 0 ? "blocks.previous" : "blocks.next" }
    var title: String { step < 0 ? L("Попередній блок") : L("Наступний блок") }
    var symbol: String { step < 0 ? "arrow.up.to.line" : "arrow.down.to.line" }
    let category = CommandCategory.session
    var shortcut: CommandShortcut? { CommandShortcut(key: step < 0 ? "↑" : "↓") }
    var isLogged: Bool { false }
    var isEnabled: Bool { pane.visibleBlocks.contains { !$0.isSystem } }

    func execute() {
        pane.moveBlockFocus(by: step)
    }
}

/// ⌥⌘C — скопіювати вивід вибраного (⌘↑/⌘↓) або останнього блоку без промпту й підпису.
@MainActor
final class CopyBlockOutputCommand: TerminalCommand {
    let id = "blocks.copy-output"
    var title: String { L("Копіювати вивід команди") }
    let symbol = "doc.on.clipboard"
    let category = CommandCategory.session
    let shortcut: CommandShortcut? = CommandShortcut(key: "c", modifiers: [.command, .option])
    var isLogged: Bool { false }

    private let pane: TerminalPane

    init(pane: TerminalPane) {
        self.pane = pane
    }

    /// Блок, чий вивід копіюється.
    var block: OutputBlock? {
        let commands = pane.visibleBlocks.filter { !$0.isSystem }
        if let focus = pane.focusedBlock, let block = commands.first(where: { $0.id == focus.id }) { return block }
        return commands.last
    }

    var isEnabled: Bool { !(block?.lines.isEmpty ?? true) }

    func execute() {
        guard let block else { return }
        NSPasteboard.general.clearContents()
        NSPasteboard.general.setString(block.lines.map(\.text).joined(separator: "\n"), forType: .string)
    }
}

/// ⇧⌘E — лише команди з помилками (і та, що виконується). Повторне натискання показує всі.
@MainActor
final class ToggleFailuresFilterCommand: TerminalCommand {
    let id = "blocks.only-failures"
    var title: String { L("Лише команди з помилками") }
    let symbol = "exclamationmark.octagon"
    let category = CommandCategory.session
    let shortcut: CommandShortcut? = CommandShortcut(key: "e", modifiers: [.command, .shift])

    private let pane: TerminalPane

    init(pane: TerminalPane) {
        self.pane = pane
    }

    func execute() {
        pane.showsOnlyFailures.toggle()
    }

    var isUndoable: Bool { true }

    func undo() {
        pane.showsOnlyFailures.toggle()
    }
}
