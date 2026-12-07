import Foundation
import Combine

/// Клієнт патерну «Команда»: створює конкретні команди, прив'язуючи їх до одержувачів
/// (активної панелі, її сесії, моделі вкладок), і передає ініціатору.
///
/// Меню «Термінал», кнопки на панелі вікна, гарячі клавіші та палітра ⇧⌘P беруть команди
/// звідси — тому кожна дія описана рівно в одному класі.
@MainActor
final class CommandCenter: ObservableObject {
    let workspace: WorkspaceModel
    let invoker: CommandInvoker
    /// Одержувач команд «Тема: …» (ЛР6); у тестах команд без тем — `nil`.
    let theme: ThemeStore?
    /// Картки довідки для `:help` (ЛР8); у тестах — `nil`.
    let helpCards: (any HelpCardRepository)?
    /// Tab-автодоповнення (курсова); у тестах — `nil`.
    let completion: (any CompletionProvider)?
    /// Таблиці об'єктів для :grid (курсова); у тестах — `nil`.
    let objectTables: (any ObjectTableProvider)?
    /// Синтаксис команд для панелі довідки (курсова); у тестах — `nil`.
    let commandSyntax: (any CommandSyntaxProvider)?
    @Published var showsPalette = false
    /// Вікно «Сесії сервера» (ЛР9).
    @Published var showsServerSessions = false

    private var subscriptions: Set<AnyCancellable> = []
    private var paneSubscriptions: Set<AnyCancellable> = []

    init(workspace: WorkspaceModel, invoker: CommandInvoker = CommandInvoker(), theme: ThemeStore? = nil,
         helpCards: (any HelpCardRepository)? = nil, completion: (any CompletionProvider)? = nil,
         objectTables: (any ObjectTableProvider)? = nil, commandSyntax: (any CommandSyntaxProvider)? = nil) {
        self.workspace = workspace
        self.invoker = invoker
        self.theme = theme
        self.helpCards = helpCards
        self.completion = completion
        self.objectTables = objectTables
        self.commandSyntax = commandSyntax
        // Зміна мови (ЛР8) — меню «Термінал» перебудовується з новими назвами команд.
        LanguageStore.shared.$language
            .dropFirst()
            .sink { [weak self] _ in self?.objectWillChange.send() }
            .store(in: &subscriptions)
        theme?.objectWillChange
            .sink { [weak self] in self?.objectWillChange.send() }
            .store(in: &subscriptions)
        // Меню перераховує доступність команд, коли змінюються вкладки, журнал або стан сесій.
        workspace.objectWillChange
            .sink { [weak self] in self?.objectWillChange.send() }
            .store(in: &subscriptions)
        invoker.objectWillChange
            .sink { [weak self] in self?.objectWillChange.send() }
            .store(in: &subscriptions)
        workspace.$tabs
            .sink { [weak self] tabs in self?.observePanes(tabs.flatMap(\.panes)) }
            .store(in: &subscriptions)
    }

    private var pane: TerminalPane { workspace.activePane }

    // MARK: - Каталог команд

    /// Усі команди вікна для меню, палітри й гарячих клавіш, згруповані за розділами.
    var commands: [any TerminalCommand] {
        let pane = self.pane
        var list: [any TerminalCommand] = [
            ClearScreenCommand(session: pane.session),
            InterruptCommand(dispatcher: pane.dispatcher),
            MoveBlockFocusCommand(step: -1, pane: pane),
            MoveBlockFocusCommand(step: 1, pane: pane),
            CopyBlockOutputCommand(pane: pane),
            ToggleFailuresFilterCommand(pane: pane),
            ExplainErrorCommand(pane: pane),
            ToggleHelpPanelCommand(pane: pane),
            NewTabCommand(workspace: workspace),
            NewPrivateTabCommand(workspace: workspace),
            SplitPaneCommand(workspace: workspace),
            ClosePaneCommand(workspace: workspace),
            FocusNextPaneCommand(workspace: workspace),
            SelectTabCommand(offset: 1, workspace: workspace),
            SelectTabCommand(offset: -1, workspace: workspace),
        ]
        if workspace.canOpenTab(backend: .zsh) {
            list.insert(NewShellTabCommand(.zsh, workspace: workspace), at: 10)
        }
        list += ExecutionMode.allCases.map { SetExecutionModeCommand($0, dispatcher: pane.dispatcher) }
        if pane.makeBackend != nil {
            list += BackendKind.allCases.map { SwitchBackendCommand($0, pane: pane) }
            list += [AttachServerSessionCommand(selector: nil, pane: pane), ShowServerSessionsCommand(center: self)]
        }
        list += [
            RerunFromHistoryCommand(pane: pane, invoker: invoker),
            ShowHistoryCommand(pane: pane),
            UndoLastCommand(invoker: invoker),
            ShowPaletteCommand(center: self),
        ]
        if let theme {
            list += ThemeKind.allCases.map { ApplyThemeCommand($0, theme: theme) }
        }
        return list
    }

    func command(id: String) -> (any TerminalCommand)? {
        commands.first { $0.id == id }
    }

    // MARK: - Виконання

    @discardableResult
    func perform(_ command: any TerminalCommand) -> Bool {
        invoker.execute(command)
    }

    @discardableResult
    func perform(id: String) -> Bool {
        guard let command = command(id: id) else { return false }
        return perform(command)
    }

    /// Enter у рядку вводу конкретної панелі.
    @discardableResult
    func submit(_ text: String, in pane: TerminalPane,
                source: CommandSource = .typed, forcing kind: ExecutionKind? = nil) -> Bool {
        // «:theme dark» — вбудована команда терміналу, її виконує інтерпретатор міні-мови (ЛР8).
        if kind == nil, DirectiveParser.isDirective(text) {
            return perform(RunDirectiveCommand(text, in: pane, center: self))
        }
        return perform(RunInputCommand(text, in: pane, source: source, forcing: kind))
    }

    /// Виконати команду, обрану в історії (кнопка «Виконати» у вікні історії).
    @discardableResult
    func rerun(_ command: String, in pane: TerminalPane) -> Bool {
        perform(RerunFromHistoryCommand(pane: pane, invoker: invoker, command: command))
    }

    /// Закрити конкретну панель (хрестик на вкладці або в заголовку панелі).
    @discardableResult
    func close(_ pane: TerminalPane) -> Bool {
        perform(ClosePaneCommand(workspace: workspace, pane: pane))
    }

    /// Закрити вкладку (хрестик на вкладці).
    @discardableResult
    func closeTab(_ tabID: UUID) -> Bool {
        perform(CloseTabCommand(workspace: workspace, tabID: tabID))
    }

    /// Закриття вікна.
    func shutdown() {
        invoker.discardAll()
        workspace.shutdownAll()
    }

    // MARK: - Спостереження

    /// Підписка лише на зміну стану сесій і режиму, а не на кожен рядок виводу.
    private func observePanes(_ panes: [TerminalPane]) {
        paneSubscriptions.removeAll()
        for pane in panes {
            pane.session.$state
                .removeDuplicates()
                .dropFirst()
                .sink { [weak self] _ in self?.objectWillChange.send() }
                .store(in: &paneSubscriptions)
            pane.dispatcher.$mode
                .dropFirst()
                .sink { [weak self] _ in self?.objectWillChange.send() }
                .store(in: &paneSubscriptions)
            pane.session.$backendKind
                .dropFirst()
                .sink { [weak self] _ in self?.objectWillChange.send() }
                .store(in: &paneSubscriptions)
        }
    }
}
