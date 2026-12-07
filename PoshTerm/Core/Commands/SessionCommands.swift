import Foundation

// Конкретні команди, одержувач яких — одна панель: її сесія (`TerminalSession`)
// і контекст стратегій (`CommandDispatcher`, ЛР4).

/// Виконати рядок вводу (Enter). Команда зберігає сам рядок, джерело і примусову стратегію,
/// тому той самий об'єкт можна записати в журнал або повторити.
@MainActor
final class RunInputCommand: TerminalCommand {
    let id = "session.run"
    let category = CommandCategory.session
    let symbol = "return"

    let text: String
    let source: CommandSource
    let forcedKind: ExecutionKind?
    private let pane: TerminalPane
    /// Задача виконання — у тестах її можна дочекатися.
    private(set) var task: Task<ExecutionResult?, Never>?

    init(_ text: String, in pane: TerminalPane, source: CommandSource = .typed, forcing kind: ExecutionKind? = nil) {
        self.text = text
        self.pane = pane
        self.source = source
        self.forcedKind = kind
    }

    var title: String { L("Виконати: %@", text) }

    var isEnabled: Bool {
        !text.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty
            && pane.dispatcher.canRun(text, forcing: forcedKind)
    }

    func execute() {
        let dispatcher = pane.dispatcher
        let (text, source, kind) = (self.text, self.source, forcedKind)
        pane.input = ""
        task = Task { await dispatcher.run(text, source: source, forcing: kind) }
    }
}

/// Курсова: показати, що зробила б небезпечна команда, нічого не змінюючи (-WhatIf).
/// Рядок вводу не очищується: після перегляду команду можна виконати по-справжньому або виправити.
@MainActor
final class PreviewWhatIfCommand: TerminalCommand {
    let id = "session.whatif"
    let symbol = "eye"
    let category = CommandCategory.session

    let text: String
    private let pane: TerminalPane
    private(set) var task: Task<ExecutionResult?, Never>?

    init(_ text: String, in pane: TerminalPane) {
        self.text = text
        self.pane = pane
    }

    var title: String { L("Що станеться: %@", text) }

    var isEnabled: Bool {
        !text.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty
            && pane.dispatcher.canRun(text, forcing: .powershell)
    }

    func execute() {
        let dispatcher = pane.dispatcher
        let preview = DangerRules.whatIfPreview(text)
        task = Task { await dispatcher.run(preview, source: .typed, forcing: .powershell) }
    }
}

/// Очистити екран (⌘K). Блоки виводу запам'ятовуються, тож очищення можна скасувати.
@MainActor
final class ClearScreenCommand: TerminalCommand {
    let id = "session.clear"
    var title: String { L("Очистити екран") }
    let symbol = "eraser"
    let category = CommandCategory.session
    let shortcut: CommandShortcut? = CommandShortcut(key: "k")

    private let session: TerminalSession
    private var removed: [OutputBlock] = []

    init(session: TerminalSession) {
        self.session = session
    }

    /// Блок, що зараз виконується, не прибираємо — інакше його вивід нікуди буде писати.
    var isEnabled: Bool { !session.blocks.isEmpty && !session.isExecuting }
    var isUndoable: Bool { !removed.isEmpty }

    func execute() {
        removed = session.blocks
        session.clear()
    }

    func undo() {
        session.restore(blocks: removed)
        removed = []
    }
}

/// Перервати команду, що виконується (⌃C), — будь-якою стратегією.
@MainActor
final class InterruptCommand: TerminalCommand {
    let id = "session.interrupt"
    var title: String { L("Зупинити команду") }
    let symbol = "stop.fill"
    let category = CommandCategory.session
    let shortcut: CommandShortcut? = CommandShortcut(key: "c", modifiers: .control)

    private let dispatcher: CommandDispatcher

    init(dispatcher: CommandDispatcher) {
        self.dispatcher = dispatcher
    }

    var isEnabled: Bool { dispatcher.activeKind != nil }

    func execute() {
        dispatcher.stop()
    }
}

/// Перемкнути режим виконання (стратегію з ЛР4). Скасування повертає попередній режим.
@MainActor
final class SetExecutionModeCommand: TerminalCommand {
    let category = CommandCategory.mode
    let mode: ExecutionMode
    private let dispatcher: CommandDispatcher
    private var previous: ExecutionMode?

    init(_ mode: ExecutionMode, dispatcher: CommandDispatcher) {
        self.mode = mode
        self.dispatcher = dispatcher
    }

    var id: String { "mode.\(mode.rawValue)" }
    var title: String { L("Режим: %@", mode.title) }
    var isEnabled: Bool { dispatcher.mode != mode }
    var isUndoable: Bool { previous != nil }

    var symbol: String {
        mode.fixedKind?.symbol ?? "wand.and.stars"
    }

    /// ⌥⌘1 … ⌥⌘4 — у порядку перемикача на панелі вікна.
    var shortcut: CommandShortcut? {
        let index = ExecutionMode.allCases.firstIndex(of: mode) ?? 0
        return CommandShortcut(key: Character(String(index + 1)), modifiers: [.command, .option])
    }

    func execute() {
        previous = dispatcher.mode
        dispatcher.mode = mode
    }

    func undo() {
        if let previous { dispatcher.mode = previous }
        previous = nil
    }
}
