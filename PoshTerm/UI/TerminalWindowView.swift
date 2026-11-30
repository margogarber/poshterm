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
                makePrivatePane: { directory in environment.makePane(in: directory, isPrivate: true) }),
            theme: environment.theme))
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
        .onChange(of: theme.revision) { _, _ in
            if let window = window.window { applyProfile(to: window) }
        }
    }

    @ToolbarContentBuilder
    private var toolbarContent: some ToolbarContent {
        ToolbarItem(placement: .navigation) {
            ModePicker(center: center, dispatcher: workspace.activePane.dispatcher)
        }
        ToolbarItemGroup {
            CommandButton(center: center, id: "layout.newTab")
            CommandButton(center: center, id: "layout.split")
            CommandButton(center: center, id: "session.clear")
            CommandButton(center: center, id: "history.show")
            CommandButton(center: center, id: "history.undo")
            CommandButton(center: center, id: "history.palette")
            SettingsLink {
                Label("Налаштування", systemImage: "gearshape")
            }
            .help("Налаштування (⌘,)")
        }
    }

    /// Розмір вікна в символах (колонки × рядки), фон і прозорість — з профілю в БД.
    private func applyProfile(to window: NSWindow) {
        let palette = theme.palette
        let profile = theme.profile
        let charWidth = ("M" as NSString).size(withAttributes: [.font: palette.font]).width
        let lineHeight = NSLayoutManager().defaultLineHeight(for: palette.font)
        let width = CGFloat(profile.columns) * charWidth + 2 * OutputView.inset + 16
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

    var body: some View {
        if let command = center.command(id: id) {
            Button {
                center.perform(id: id)
            } label: {
                Label(command.title, systemImage: command.symbol)
            }
            .disabled(!command.isEnabled)
            .help(command.shortcut.map { "\(command.title) (\($0.symbol))" } ?? command.title)
        }
    }
}

/// Перемикач стратегії (ЛР4); вибір теж іде через команду `SetExecutionModeCommand`,
/// тож його можна скасувати ⌥⌘Z.
struct ModePicker: View {
    let center: CommandCenter
    @ObservedObject var dispatcher: CommandDispatcher

    var body: some View {
        Picker("Режим", selection: Binding(
            get: { dispatcher.mode },
            set: { center.perform(SetExecutionModeCommand($0, dispatcher: dispatcher)) })) {
            ForEach(ExecutionMode.allCases) { mode in
                Text(mode.title).tag(mode)
            }
        }
        .pickerStyle(.segmented)
        .help("Стратегія виконання: Авто — за рядком, або закріплена (⌥⌘1…⌥⌘4)")
    }
}

// MARK: - Вкладки

/// Рядок вкладок: назва — поточна папка активної панелі; «+» і хрестики — теж команди.
struct TabBarView: View {
    static let height: CGFloat = 30

    let center: CommandCenter
    @ObservedObject var workspace: WorkspaceModel
    let palette: SyntaxPalette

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
            .help("Нова вкладка (⌘T)")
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
                .help("Закрити вкладку (можна скасувати ⌥⌘Z)")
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
        .help("\(session.displayDirectory) · \(session.backendKind.title)\(session.isPrivate ? " · приватна" : "") · ⇧⌘[ ⇧⌘] — перемикання")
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

    @State private var historyItems: [String] = []
    @State private var historyIndex: Int?

    var body: some View {
        let palette = theme.palette
        VStack(spacing: 0) {
            if isSplit {
                paneHeader(palette)
            }
            OutputView(blocks: session.blocks, palette: palette, revision: theme.revision)
            Rectangle()
                .fill(Color(nsColor: palette.dimmed).opacity(0.35))
                .frame(height: 1)
            if let suggestion = dispatcher.suggestion {
                suggestionBar(suggestion, palette: palette)
            }
            promptBar(palette)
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
                        onInsert: { command in pane.input = command },
                        onRun: { command in center.rerun(command, in: pane) })
        }
        .onChange(of: dispatcher.suggestion) { _, suggestion in
            // Пропозиція AI потрапляє в рядок вводу, але не виконується без Enter.
            if let suggestion { pane.input = suggestion.command }
        }
    }

    private func paneHeader(_ palette: SyntaxPalette) -> some View {
        HStack(spacing: 6) {
            Image(systemName: "terminal")
            Text(session.prompt).lineLimit(1).truncationMode(.head)
            Spacer()
            Button {
                center.close(pane)
            } label: {
                Image(systemName: "xmark")
            }
            .buttonStyle(.plain)
            .help("Закрити панель (⇧⌘W)")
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

    /// Стратегія, яку диспетчер обере для поточного тексту (пропозиція AI — завжди PowerShell).
    private var pendingKind: ExecutionKind {
        if forcedKind(for: pane.input) != nil { return .powershell }
        return dispatcher.strategy(for: pane.input).kind
    }

    /// Довгий шлях у промпті скорочується до двох останніх папок, щоб не витісняти рядок вводу.
    private var shortPrompt: String {
        let directory = session.displayDirectory
        let limit = isSplit ? 24 : 40
        guard directory.count > limit else { return session.prompt }
        let parts = directory.split(separator: "/")
        return "PS …/" + parts.suffix(isSplit ? 1 : 2).joined(separator: "/") + ">"
    }

    private func promptBar(_ palette: SyntaxPalette) -> some View {
        HStack(spacing: 8) {
            BackendMenu(center: center, pane: pane, session: session, palette: palette)
            StrategyBadge(kind: dispatcher.activeKind ?? pendingKind, palette: palette)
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
                        onFocus: { center.workspace.activate(pane) })
            if session.isBusy {
                ProgressView().controlSize(.small)
            }
            if session.state == .running {
                Button("Зупинити", systemImage: "stop.fill") {
                    center.perform(InterruptCommand(dispatcher: dispatcher))
                }
                .help("Перервати (⌃C)")
            }
        }
        .padding(.horizontal, OutputView.inset)
        .padding(.vertical, 8)
    }

    /// Пояснення до пропозиції AI і жовта плашка для небезпечних команд.
    private func suggestionBar(_ suggestion: CommandSuggestion, palette: SyntaxPalette) -> some View {
        VStack(alignment: .leading, spacing: 6) {
            if suggestion.dangerous {
                Label("Ця команда може безповоротно видалити або змінити дані. Перевірте її перед Enter.",
                      systemImage: "exclamationmark.triangle.fill")
                    .font(.callout)
                    .foregroundStyle(.black)
                    .padding(6)
                    .frame(maxWidth: .infinity, alignment: .leading)
                    .background(Color.yellow, in: RoundedRectangle(cornerRadius: 6))
            }
            HStack(alignment: .firstTextBaseline, spacing: 6) {
                Image(systemName: "sparkles")
                Text(suggestion.explanation.isEmpty ? "Пропозиція AI-помічника" : suggestion.explanation)
                    .frame(maxWidth: .infinity, alignment: .leading)
                Text("↩ виконати · Esc скасувати")
                    .foregroundStyle(Color(nsColor: palette.dimmed))
            }
            .font(Font(palette.smallFont as CTFont))
            .foregroundStyle(Color(nsColor: palette.foreground))
        }
        .padding(.horizontal, OutputView.inset)
        .padding(.top, 8)
    }

    private var placeholder: String {
        switch session.state {
        case .starting: return session.backendKind == .demo ? "запуск демо-сесії…" : "запуск PowerShell…"
        case .running: return "виконується… (⌃C — зупинити)"
        case .failed(let message): return "\(message) · ./файл і ?? AI працюють"
        case .idle:
            if isSplit { return "команда · ⇧⌘P — усі дії" }
            switch dispatcher.mode {
            case .auto: return "команда PowerShell · ./файл · ?? опис — AI · ⇧⌘P — палітра команд"
            case .powershell: return "команда PowerShell · ↑↓ історія · ⌘R — повторити останню"
            case .executable: return "шлях до файлу й аргументи, напр. ./build.sh --release"
            case .ai: return "опишіть словами, що зробити, — AI запропонує команду"
            }
        }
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

    var body: some View {
        Menu {
            Section("Де виконуються команди") {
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
                Text("Приватна сесія — без історії")
            }
        } label: {
            Image(systemName: session.isPrivate ? "eye.slash" : session.backendKind.symbol)
                .font(Font(palette.smallFont as CTFont))
                .foregroundStyle(Color(nsColor: session.backendKind == .local ? palette.dimmed : palette.foreground))
        }
        .menuStyle(.borderlessButton)
        .menuIndicator(.hidden)
        .fixedSize()
        .help("Бекенд: \(session.backendKind.title) — \(session.backendDetail)")
    }
}

/// Значок стратегії в рядку вводу: видно, як буде виконано рядок, ще до Enter.
struct StrategyBadge: View {
    let kind: ExecutionKind
    let palette: SyntaxPalette

    var body: some View {
        Label(kind.shortTitle, systemImage: kind.symbol)
            .font(Font(palette.smallFont as CTFont))
            .foregroundStyle(color)
            .padding(.horizontal, 6)
            .padding(.vertical, 2)
            .background(color.opacity(0.15), in: Capsule())
            .lineLimit(1)
            .fixedSize()
            .help("Стратегія виконання: \(kind.title)")
    }

    private var color: Color {
        switch kind {
        case .powershell: return Color(nsColor: palette.dimmed)
        case .executable: return Color(nsColor: palette.success)
        case .ai: return .purple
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
