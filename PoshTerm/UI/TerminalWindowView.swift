import AppKit
import SwiftUI

/// Форма 1 — вікно терміналу. Створює для вікна модель вкладок (одержувач команд),
/// ініціатор і клієнт команд (`CommandCenter`) рівно один раз.
struct TerminalWindowView: View {
    private let environment: AppEnvironment
    @StateObject private var center: CommandCenter

    init(environment: AppEnvironment) {
        self.environment = environment
        _center = StateObject(wrappedValue: CommandCenter(
            workspace: WorkspaceModel(
                makePane: { directory in environment.makePane(in: directory) },
                makePrivatePane: { directory in environment.makePane(in: directory, isPrivate: true) },
                makeBackendPane: { directory, kind in environment.makePane(in: directory, backend: kind) }),
            theme: environment.theme,
            helpCards: environment.helpCards,
            completion: environment.completion,
            objectTables: environment.completion,
            commandSyntax: environment.completion))
    }

    var body: some View {
        WorkspaceView(theme: environment.theme,
                      center: center,
                      workspace: center.workspace,
                      invoker: center.invoker,
                      databaseWarning: environment.databaseWarning)
            // Меню «Термінал» отримує команди саме цього вікна, коли воно активне.
            .focusedSceneObject(center)
            .onDisappear { center.shutdown() }
    }
}

/// Вміст вікна: рядок вкладок, одна або дві панелі (split), панель інструментів.
/// Кожна кнопка тут лише передає готову команду ініціатору — логіки дій у вигляді немає.
struct WorkspaceView: View {
    @ObservedObject var theme: ThemeStore
    @ObservedObject var center: CommandCenter
    @ObservedObject var workspace: WorkspaceModel
    @ObservedObject var invoker: CommandInvoker
    let databaseWarning: String?
    /// Мова інтерфейсу (ЛР8): підписи перемальовуються одразу після перемикання.
    @ObservedObject var language = LanguageStore.shared

    @StateObject private var window = WindowReference()

    var body: some View {
        let palette = theme.palette
        let tab = workspace.selectedTab
        VStack(spacing: 0) {
            if let warning = databaseWarning ?? theme.lastError {
                Label(warning, systemImage: "exclamationmark.triangle.fill")
                    .font(.callout)
                    .foregroundStyle(.black)
                    .padding(8)
                    .frame(maxWidth: .infinity, alignment: .leading)
                    .background(Color.yellow)
            }
            TabBarView(center: center, workspace: workspace, palette: palette)
            // Split: панелі ділять ширину порівну, між ними — тонкий роздільник.
            HStack(spacing: 0) {
                ForEach(Array(tab.panes.enumerated()), id: \.element.id) { index, pane in
                    if index > 0 {
                        Rectangle()
                            .fill(Color(nsColor: palette.dimmed).opacity(0.5))
                            .frame(width: 1)
                    }
                    TerminalPaneView(theme: theme,
                                     center: center,
                                     pane: pane,
                                     dispatcher: pane.dispatcher,
                                     session: pane.session,
                                     isActive: pane.id == tab.activePaneID,
                                     isSplit: tab.isSplit)
                        .frame(minWidth: 260, maxWidth: .infinity)
                }
            }
            .id(tab.id)
        }
        .background(Color(nsColor: palette.background).opacity(theme.profile.opacity))
        .background(WindowAccessor { window in
            self.window.window = window
            applyProfile(to: window)
        })
        .navigationTitle("PoshTerm — \(workspace.activeDirectory)")
        .toolbar { toolbarContent }
        .sheet(isPresented: $center.showsPalette) {
            CommandPaletteView(center: center, invoker: invoker)
        }
        .sheet(isPresented: $center.showsServerSessions) {
            ServerSessionsView(center: center, pane: workspace.activePane)
        }
        .onChange(of: theme.revision) { _, _ in
            if let window = window.window { applyProfile(to: window) }
        }
    }

    @ToolbarContentBuilder
    private var toolbarContent: some ToolbarContent {
        ToolbarItem(placement: .navigation) {
            ModePicker(center: center, dispatcher: workspace.activePane.dispatcher)
        }
        // Оболонка і місце виконання активної панелі (ЛР8–ЛР9) — у верхньому меню вікна.
        ToolbarItem(placement: .navigation) {
            ShellPicker(center: center, pane: workspace.activePane, session: workspace.activePane.session,
                        powerShellFallback: powerShellFallback)
        }
        ToolbarItem(placement: .navigation) {
            LocationMenu(center: center, pane: workspace.activePane, session: workspace.activePane.session,
                         powerShellFallback: powerShellFallback, showsServerSessions: $center.showsServerSessions)
        }
        ToolbarItemGroup {
            CommandButton(center: center, id: "layout.newTab")
            CommandButton(center: center, id: "layout.split")
            CommandButton(center: center, id: "session.clear")
            CommandButton(center: center, id: "history.show")
            CommandButton(center: center, id: "history.undo")
            CommandButton(center: center, id: "history.palette")
            SettingsLink {
                Label(L("Налаштування"), systemImage: "gearshape")
            }
            .help(L("Налаштування (⌘,)"))
            .id(language.language)
        }
    }

    static let minimumWidth: CGFloat = 1340

    /// PowerShell на цьому Mac: справжній pwsh або демо, якщо pwsh не встановлено.
    private var powerShellFallback: BackendKind { PwshProcess.locate() == nil ? .demo : .local }

    /// Розмір вікна в символах (колонки × рядки), фон і прозорість — з профілю в БД.
    private func applyProfile(to window: NSWindow) {
        let palette = theme.palette
        let profile = theme.profile
        let charWidth = ("M" as NSString).size(withAttributes: [.font: palette.font]).width
        let lineHeight = NSLayoutManager().defaultLineHeight(for: palette.font)
        // Не вужче за панель інструментів (ЛР9: перемикач оболонки і меню сервера), щоб кнопки не ховалися за «»».
        let width = max(CGFloat(profile.columns) * charWidth + 2 * OutputView.inset + 16, Self.minimumWidth)
        let height = CGFloat(profile.rows) * lineHeight + 2 * OutputView.inset + 46 + TabBarView.height
        window.setContentSize(NSSize(width: width.rounded(.up), height: height.rounded(.up)))
        window.appearance = NSAppearance(named: palette.appearance)
        window.isOpaque = profile.opacity >= 0.999
        window.backgroundColor = window.isOpaque ? palette.background : .clear
    }
}

/// Кнопка панелі інструментів для команди з каталогу: назва, значок, підказка з гарячою
/// клавішею і доступність беруться з самої команди.
struct CommandButton: View {
    @ObservedObject var center: CommandCenter
    let id: String
    @ObservedObject var language = LanguageStore.shared

    var body: some View {
        if let command = center.command(id: id) {
            Button {
                center.perform(id: id)
            } label: {
                Label(command.title, systemImage: command.symbol)
            }
            .disabled(!command.isEnabled)
            .help(command.shortcut.map { "\(command.title) (\($0.symbol))" } ?? command.title)
            .id(language.language)
        }
    }
}

/// Перемикач стратегії (ЛР4); вибір теж іде через команду `SetExecutionModeCommand`,
/// тож його можна скасувати ⌥⌘Z.
struct ModePicker: View {
    let center: CommandCenter
    @ObservedObject var dispatcher: CommandDispatcher
    @ObservedObject var language = LanguageStore.shared

    var body: some View {
        Picker(L("Режим"), selection: Binding(
            get: { dispatcher.mode },
            set: { center.perform(SetExecutionModeCommand($0, dispatcher: dispatcher)) })) {
            ForEach(ExecutionMode.allCases) { mode in
                Text(mode.title).tag(mode)
            }
        }
        .pickerStyle(.segmented)
        .help(L("Стратегія виконання: Авто — за рядком, або закріплена (⌥⌘1…⌥⌘4)"))
        // Сегменти панелі інструментів AppKit кешує — нова мова пересоздає перемикач.
        .id(language.language)
    }
}

// MARK: - Вкладки

/// Рядок вкладок: назва — поточна папка активної панелі; «+» і хрестики — теж команди.
struct TabBarView: View {
    static let height: CGFloat = 30

    let center: CommandCenter
    @ObservedObject var workspace: WorkspaceModel
    let palette: SyntaxPalette
    @ObservedObject var language = LanguageStore.shared

    var body: some View {
        HStack(spacing: 4) {
            ForEach(Array(workspace.tabs.enumerated()), id: \.element.id) { index, tab in
                TabChip(session: tab.activePane.session,
                        number: index + 1,
                        isSelected: tab.id == workspace.selectedTabID,
                        isSplit: tab.isSplit,
                        canClose: workspace.tabs.count > 1,
                        palette: palette,
                        onSelect: { workspace.select(tabID: tab.id) },
                        onClose: { center.closeTab(tab.id) })
            }
            Button {
                center.perform(id: "layout.newTab")
            } label: {
                Image(systemName: "plus")
                    .frame(width: 22, height: 22)
                    .contentShape(Rectangle())
            }
            .buttonStyle(.plain)
            .foregroundStyle(Color(nsColor: palette.dimmed))
            .help(L("Нова вкладка (⌘T)"))
            Spacer(minLength: 0)
        }
        .padding(.horizontal, 6)
        .frame(height: Self.height)
        .background(Color(nsColor: palette.dimmed).opacity(0.12))
    }
}

struct TabChip: View {
    @ObservedObject var session: TerminalSession
    let number: Int
    let isSelected: Bool
    let isSplit: Bool
    let canClose: Bool
    let palette: SyntaxPalette
    let onSelect: () -> Void
    let onClose: () -> Void
    @ObservedObject var language = LanguageStore.shared

    private var folder: String {
        let path = session.displayDirectory
        return path == "~" || path == "/" ? path : (path as NSString).lastPathComponent
    }

    /// Значок вкладки: приватна, не локальний бекенд (ЛР7), split або звичайна.
    private var symbol: String {
        if session.isPrivate { return "eye.slash" }
        if session.backendKind != .local { return session.backendKind.symbol }
        return isSplit ? "rectangle.split.2x1" : "terminal"
    }

    var body: some View {
        HStack(spacing: 5) {
            Image(systemName: symbol)
                .font(.system(size: 10))
            Text(folder)
                .lineLimit(1)
            if session.isBusy {
                ProgressView().controlSize(.mini)
            }
            if canClose {
                Button(action: onClose) {
                    Image(systemName: "xmark").font(.system(size: 9, weight: .bold))
                }
                .buttonStyle(.plain)
                .help(L("Закрити вкладку (можна скасувати ⌥⌘Z)"))
            }
        }
        .font(Font(palette.smallFont as CTFont))
        .foregroundStyle(Color(nsColor: isSelected ? palette.foreground : palette.dimmed))
        .padding(.horizontal, 10)
        .frame(height: 22)
        .background(isSelected ? Color(nsColor: palette.background) : Color.clear,
                    in: RoundedRectangle(cornerRadius: 5))
        .overlay(RoundedRectangle(cornerRadius: 5)
            .stroke(Color(nsColor: palette.dimmed).opacity(isSelected ? 0.5 : 0), lineWidth: 1))
        .contentShape(Rectangle())
        .onTapGesture(perform: onSelect)
        .help("\(session.displayDirectory) · \(session.backendKind.title)\(session.isPrivate ? L(" · приватна") : "") · ⇧⌘[ ⇧⌘] — " + L("перемикання"))
    }
}

// MARK: - Панель

/// Одна панель: вивід блоками, рядок вводу з промптом і значком стратегії,
/// пропозиція AI, історія команд з БД (↑↓ і ⌘Y).
struct TerminalPaneView: View {
    @ObservedObject var theme: ThemeStore
    let center: CommandCenter
    @ObservedObject var pane: TerminalPane
    @ObservedObject var dispatcher: CommandDispatcher
    @ObservedObject var session: TerminalSession
    let isActive: Bool
    let isSplit: Bool
    @ObservedObject var language = LanguageStore.shared

    @State private var historyItems: [String] = []
    @State private var historyIndex: Int?
    /// Курсова: підказка з історії для набраного тексту.
    @State private var historySuggestion: String?
    /// Курсова: панель довідки — команда в рядку вводу і її синтаксис від PowerShell (кеш за назвою).
    @State private var helpTopic: String?
    @State private var syntaxCache: [String: CommandSyntax] = [:]

    var body: some View {
        let palette = theme.palette
        HStack(spacing: 0) {
        VStack(spacing: 0) {
            if isSplit {
                paneHeader(palette)
            }
            if pane.showsOnlyFailures {
                Label(L("Показано лише команди з помилками · ⇧⌘E — усі"), systemImage: "line.3.horizontal.decrease.circle")
                    .font(Font(palette.smallFont as CTFont))
                    .foregroundStyle(Color(nsColor: palette.error))
                    .frame(maxWidth: .infinity, alignment: .leading)
                    .padding(.horizontal, OutputView.inset)
                    .padding(.top, 6)
            }
            OutputView(blocks: pane.visibleBlocks, palette: palette, revision: theme.revision, language: language.language,
                       focus: pane.focusedBlock)
                .sheet(item: $pane.grid) { table in
                    ObjectGridView(table: table) { pane.grid = nil }
                }
            Rectangle()
                .fill(Color(nsColor: palette.dimmed).opacity(0.35))
                .frame(height: 1)
            if let suggestion = dispatcher.suggestion {
                suggestionBar(suggestion, palette: palette)
            } else if let danger = SyntaxHighlighter.analyze(pane.input, dialect: session.dialect).dangerousCommand {
                dangerBar(danger)
            } else if pane.input.isEmpty, !session.isExecuting,
                      let failed = ErrorExplanation.lastFailedBlock(in: session.blocks) {
                // Курсова: команда впала — одна кнопка, щоб AI пояснив чому і запропонував виправлення.
                HStack(spacing: 8) {
                    Image(systemName: "xmark.octagon").foregroundStyle(Color(nsColor: palette.error))
                    Text(L("«%@» завершилась з кодом %ld", failed.command, failed.exitCode ?? 1))
                        .lineLimit(1)
                        .truncationMode(.middle)
                    Spacer()
                    Button(L("Пояснити помилку (AI)"), systemImage: "sparkles") {
                        center.perform(ExplainErrorCommand(pane: pane))
                    }
                    .help(L("Локальна модель Ollama пояснить причину і запропонує виправлену команду (⌥⌘E)"))
                }
                .font(Font(palette.smallFont as CTFont))
                .foregroundStyle(Color(nsColor: palette.dimmed))
                .padding(.horizontal, OutputView.inset)
                .padding(.top, 6)
            } else if isActive, let historySuggestion {
                Text(L("↪ %@   → — вставити", historySuggestion))
                    .font(Font(palette.smallFont as CTFont))
                    .foregroundStyle(Color(nsColor: palette.dimmed))
                    .lineLimit(1)
                    .truncationMode(.tail)
                    .frame(maxWidth: .infinity, alignment: .leading)
                    .padding(.horizontal, OutputView.inset)
                    .padding(.top, 6)
            }
            promptBar(palette)
        }
            if pane.showsHelp {
                Divider()
                HelpPanel(topic: helpTopic,
                          card: helpTopic.flatMap { topic in
                              try? center.helpCards?.card(for: syntaxCache[topic]?.name ?? topic)
                          },
                          syntax: helpTopic.flatMap { syntaxCache[$0] },
                          palette: palette,
                          onInsertExample: { pane.input = $0 },
                          onClose: { pane.showsHelp = false })
            }
        }
        .background(Color(nsColor: palette.background).opacity(theme.profile.opacity))
        .overlay {
            // Активна панель розділеного вікна підсвічена рамкою, неактивна — трохи притлумлена.
            if isSplit {
                Rectangle()
                    .stroke(isActive ? Color.accentColor : Color.clear, lineWidth: 2)
                    .allowsHitTesting(false)
            }
        }
        .opacity(isSplit && !isActive ? 0.8 : 1)
        .sheet(isPresented: $pane.showsHistory) {
            HistoryView(repository: session.history,
                        currentDirectory: session.workingDirectory,
                        onInsert: { command in pane.input = command },
                        onRun: { command in center.rerun(command, in: pane) })
        }
        .onChange(of: pane.showsHelp) { _, shown in
            if shown {
                helpTopic = nil
                updateHelpTopic(pane.input)
            }
        }
        .onChange(of: pane.input) { _, input in
            updateHelpTopic(input)
            historySuggestion = historyIndex == nil
                ? HistorySuggestion.match(input, in: session.recentCommands(limit: 300)) : nil
        }
        .onChange(of: dispatcher.suggestion) { _, suggestion in
            // Пропозиція AI потрапляє в рядок вводу, але не виконується без Enter.
            if let suggestion { pane.input = suggestion.command }
        }
    }

    private func paneHeader(_ palette: SyntaxPalette) -> some View {
        HStack(spacing: 6) {
            Image(systemName: session.backendKind == .zsh ? "apple.terminal" : "terminal")
            Text(session.prompt).lineLimit(1).truncationMode(.head)
            Spacer()
            Button {
                center.close(pane)
            } label: {
                Image(systemName: "xmark")
            }
            .buttonStyle(.plain)
            .help(L("Закрити панель (⇧⌘W)"))
        }
        .font(Font(palette.smallFont as CTFont))
        .foregroundStyle(Color(nsColor: isActive ? palette.foreground : palette.dimmed))
        .padding(.horizontal, OutputView.inset)
        .padding(.vertical, 4)
        .background(Color(nsColor: palette.dimmed).opacity(isActive ? 0.22 : 0.1))
        .contentShape(Rectangle())
        .onTapGesture { center.workspace.activate(pane) }
    }

    // MARK: - Рядок вводу

    /// Стратегія, яку диспетчер обере для поточного тексту (пропозиція AI — завжди оболонка).
    /// «:theme dark» — вбудована команда (ЛР8), її виконає інтерпретатор, а не диспетчер.
    private var pendingKind: ExecutionKind {
        if DirectiveParser.isDirective(pane.input) { return .directive }
        if forcedKind(for: pane.input) != nil { return .powershell }
        return dispatcher.strategy(for: pane.input).kind
    }

    /// Довгий шлях у промпті скорочується до двох останніх папок, щоб не витісняти рядок вводу.
    private var shortPrompt: String {
        let directory = session.displayDirectory
        let limit = isSplit ? 24 : 40
        guard directory.count > limit else { return session.prompt }
        let parts = directory.split(separator: "/")
        return session.dialect.prompt("…/" + parts.suffix(isSplit ? 1 : 2).joined(separator: "/"))
    }

    private func promptBar(_ palette: SyntaxPalette) -> some View {
        HStack(spacing: 8) {
            BackendMenu(center: center, pane: pane, session: session, palette: palette)
            StrategyBadge(kind: dispatcher.activeKind ?? pendingKind, palette: palette, dialect: session.dialect)
            Text(shortPrompt)
                .font(Font(palette.boldFont as CTFont))
                .foregroundStyle(Color(nsColor: palette.dimmed))
                .lineLimit(1)
                .fixedSize()
                .help(session.prompt)
            PromptField(text: $pane.input,
                        font: palette.font,
                        textColor: palette.foreground,
                        cursorColor: palette.cursor,
                        selectionColor: palette.selection,
                        placeholder: placeholder,
                        isActive: isActive,
                        onSubmit: submit,
                        onHistory: navigateHistory,
                        onEscape: { pane.input = ""; historyIndex = nil; dispatcher.dismissSuggestion() },
                        onFocus: { center.workspace.activate(pane) },
                        onComplete: completionHandler,
                        onAcceptSuggestion: { historySuggestion },
                        colorize: { [dialect = session.dialect] text in
                            // ЛР8: рядок вводу підсвічується тим самим інтерпретатором, що й вивід.
                            SyntaxHighlighter.colors(for: text, palette: palette, dialect: dialect)
                        })
            if session.isBusy {
                ProgressView().controlSize(.small)
            }
            if session.state == .running {
                Button(L("Зупинити"), systemImage: "stop.fill") {
                    center.perform(InterruptCommand(dispatcher: dispatcher))
                }
                .help(L("Перервати (⌃C)"))
            }
        }
        .padding(.horizontal, OutputView.inset)
        .padding(.vertical, 8)
    }

    /// Пояснення до пропозиції AI і жовта плашка для небезпечних команд.
    private func suggestionBar(_ suggestion: CommandSuggestion, palette: SyntaxPalette) -> some View {
        VStack(alignment: .leading, spacing: 6) {
            if suggestion.dangerous {
                Label(L("Ця команда може безповоротно видалити або змінити дані. Перевірте її перед Enter."),
                      systemImage: "exclamationmark.triangle.fill")
                    .font(.callout)
                    .foregroundStyle(.black)
                    .padding(6)
                    .frame(maxWidth: .infinity, alignment: .leading)
                    .background(Color.yellow, in: RoundedRectangle(cornerRadius: 6))
            }
            HStack(alignment: .firstTextBaseline, spacing: 6) {
                Image(systemName: "sparkles")
                Text(suggestion.explanation.isEmpty ? L("Пропозиція AI-помічника") : suggestion.explanation)
                    .frame(maxWidth: .infinity, alignment: .leading)
                Text(L("↩ виконати · Esc скасувати"))
                    .foregroundStyle(Color(nsColor: palette.dimmed))
            }
            .font(Font(palette.smallFont as CTFont))
            .foregroundStyle(Color(nsColor: palette.foreground))
        }
        .padding(.horizontal, OutputView.inset)
        .padding(.top, 8)
    }

    private var placeholder: String {
        let shell = session.dialect.title
        switch session.state {
        case .starting: return session.backendKind == .demo ? L("запуск демо-сесії…") : L("запуск %@…", shell)
        case .running: return L("виконується… (⌃C — зупинити)")
        case .failed(let message): return message + L(" · ./файл і ?? AI працюють")
        case .idle:
            if isSplit { return L("команда · :help · ⇧⌘P — усі дії") }
            switch dispatcher.mode {
            case .auto: return L("команда %@ · ./файл · ?? опис — AI · :help — вбудовані команди", shell)
            case .powershell: return L("команда %@ · ↑↓ історія · ⌘R — повторити останню", shell)
            case .executable: return L("шлях до файлу й аргументи, напр. ./build.sh --release")
            case .ai: return L("опишіть словами, що зробити, — AI запропонує команду")
            }
        }
    }

    /// ЛР8: інтерпретатор знайшов у рядку вводу небезпечну команду — попереджаємо ще до Enter.
    /// Курсова: для командлетів PowerShell — кнопка «Що станеться?», що запускає команду з -WhatIf.
    private func dangerBar(_ usage: CommandUsage) -> some View {
        HStack(spacing: 8) {
            Label(L("«%@» може безповоротно видалити дані або змінити систему — перевірте команду перед Enter.", usage.name),
                  systemImage: "exclamationmark.triangle.fill")
                .frame(maxWidth: .infinity, alignment: .leading)
            if session.dialect == .powershell, DangerRules.supportsWhatIf(usage) {
                Button(L("Що станеться?"), systemImage: "eye") {
                    center.perform(PreviewWhatIfCommand(pane.input, in: pane))
                }
                .disabled(session.isBusy)
                .help(L("Виконати з -WhatIf: PowerShell лише опише зміни, нічого не видаляючи"))
            }
        }
            .font(.callout)
            .foregroundStyle(.black)
            .padding(6)
            .background(Color.yellow, in: RoundedRectangle(cornerRadius: 6))
            .padding(.horizontal, OutputView.inset)
            .padding(.top, 8)
    }

    // MARK: - Дії

    /// Пропозицію AI (навіть відредаговану) виконуємо в PowerShell, а не відправляємо знову в AI.
    private func forcedKind(for text: String) -> ExecutionKind? {
        guard dispatcher.suggestion != nil, !text.hasPrefix(AIAssistStrategy.prefix) else { return nil }
        return .powershell
    }

    /// Enter: рядок загортається в `RunInputCommand` і передається ініціатору.
    private func submit() {
        let command = pane.input
        let forced = forcedKind(for: command)
        let source: CommandSource = forced != nil && command == dispatcher.suggestion?.command ? .ai : .typed
        guard center.submit(command, in: pane, source: source, forcing: forced) else {
            NSSound.beep()
            return
        }
        historyIndex = nil
    }

    /// Курсова: команда в рядку вводу (остання в конвеєрі) → тема панелі довідки; синтаксис — від pwsh.
    private func updateHelpTopic(_ input: String) {
        guard pane.showsHelp else { return }
        let topic = SyntaxHighlighter.analyze(input, dialect: session.dialect).commands.last?.name
        guard topic != helpTopic else { return }
        helpTopic = topic
        guard let topic, session.dialect == .powershell, syntaxCache[topic] == nil,
              let provider = center.commandSyntax else { return }
        Task { @MainActor in
            if let syntax = await provider.syntax(for: topic) { syntaxCache[topic] = syntax }
        }
    }

    /// Tab: доповнення PowerShell (TabExpansion2). Для zsh — `nil`: Tab лише подає звуковий сигнал.
    private var completionHandler: (@MainActor (String, Int) async -> CompletionResult?)? {
        guard session.dialect == .powershell, let provider = center.completion else { return nil }
        let directory = session.workingDirectory
        return { text, cursor in await provider.complete(text, cursor: cursor, directory: directory) }
    }

    /// ↑ — старіша команда, ↓ — новіша; після найновішої — порожній рядок.
    private func navigateHistory(older: Bool) -> String? {
        if historyIndex == nil { historyItems = session.recentCommands() }
        guard !historyItems.isEmpty else { return nil }
        if older {
            let next = min((historyIndex ?? -1) + 1, historyItems.count - 1)
            historyIndex = next
            return historyItems[next]
        }
        guard let current = historyIndex else { return nil }
        if current == 0 {
            historyIndex = nil
            return ""
        }
        historyIndex = current - 1
        return historyItems[current - 1]
    }
}

/// Меню бекенду сесії (ЛР7, патерн «Міст»): та сама панель, інша реалізація.
/// Вибір іде через `SwitchBackendCommand`, тож його видно в журналі і можна скасувати ⌥⌘Z.
struct BackendMenu: View {
    let center: CommandCenter
    let pane: TerminalPane
    @ObservedObject var session: TerminalSession
    let palette: SyntaxPalette
    @ObservedObject var language = LanguageStore.shared

    var body: some View {
        Menu {
            Section(L("Де виконуються команди")) {
                ForEach(BackendKind.allCases) { kind in
                    Button {
                        center.perform(SwitchBackendCommand(kind, pane: pane))
                    } label: {
                        Label(kind == session.backendKind ? "\(kind.title) ✓" : kind.title, systemImage: kind.symbol)
                    }
                    .disabled(kind == session.backendKind || session.isExecuting)
                    .help(kind.summary)
                }
            }
            if session.isPrivate {
                Text(L("Приватна сесія — без історії"))
            }
        } label: {
            Image(systemName: session.isPrivate ? "eye.slash" : session.backendKind.symbol)
                .font(Font(palette.smallFont as CTFont))
                .foregroundStyle(Color(nsColor: session.backendKind == .local ? palette.dimmed : palette.foreground))
        }
        .menuStyle(.borderlessButton)
        .menuIndicator(.hidden)
        .fixedSize()
        .help(L("Бекенд: %@", session.backendKind.title) + " — " + session.backendDetail)
    }
}

/// Значок стратегії в рядку вводу: видно, як буде виконано рядок, ще до Enter.
struct StrategyBadge: View {
    let kind: ExecutionKind
    let palette: SyntaxPalette
    /// Мова оболонки (ЛР8): для стратегії «оболонка» на значку — PowerShell або zsh.
    var dialect: ShellDialect = .powershell

    private var title: String { kind == .powershell ? dialect.title : kind.shortTitle }

    var body: some View {
        Label(title, systemImage: kind.symbol)
            .font(Font(palette.smallFont as CTFont))
            .foregroundStyle(color)
            .padding(.horizontal, 6)
            .padding(.vertical, 2)
            .background(color.opacity(0.15), in: Capsule())
            .lineLimit(1)
            .fixedSize()
            .help(L("Стратегія виконання: %@", kind == .powershell ? dialect.title : kind.title))
    }

    private var color: Color {
        switch kind {
        case .powershell: return Color(nsColor: palette.dimmed)
        case .executable: return Color(nsColor: palette.success)
        case .ai: return .purple
        case .directive: return .orange
        }
    }
}

/// Слабке посилання на NSWindow, у якому показано SwiftUI-вигляд.
@MainActor
final class WindowReference: ObservableObject {
    weak var window: NSWindow?
}

/// Дає доступ до NSWindow з SwiftUI, щойно вигляд потрапив у вікно.
struct WindowAccessor: NSViewRepresentable {
    let onWindow: (NSWindow) -> Void

    func makeNSView(context: Context) -> WindowObservingView {
        let view = WindowObservingView()
        view.onWindow = onWindow
        return view
    }

    func updateNSView(_ view: WindowObservingView, context: Context) {
        view.onWindow = onWindow
    }
}

final class WindowObservingView: NSView {
    var onWindow: ((NSWindow) -> Void)?

    override func viewDidMoveToWindow() {
        super.viewDidMoveToWindow()
        // Відкладаємо на наступний цикл, щоб не змінювати вікно посеред оновлення SwiftUI.
        if window != nil { perform(#selector(notifyWindow), with: nil, afterDelay: 0) }
    }

    @objc private func notifyWindow() {
        if let window { onWindow?(window) }
    }
}
