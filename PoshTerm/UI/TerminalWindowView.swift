import AppKit
import SwiftUI

/// Форма 1 — вікно терміналу. Створює для вікна власну сесію і контекст стратегій
/// (`CommandDispatcher`) рівно один раз і передає їх у `TerminalPaneView`.
struct TerminalWindowView: View {
    private let environment: AppEnvironment
    @StateObject private var dispatcher: CommandDispatcher

    init(environment: AppEnvironment) {
        self.environment = environment
        _dispatcher = StateObject(wrappedValue: CommandDispatcher(
            session: TerminalSession(history: environment.history),
            assistant: environment.assistant))
    }

    var body: some View {
        TerminalPaneView(theme: environment.theme,
                         dispatcher: dispatcher,
                         session: dispatcher.session,
                         databaseWarning: environment.databaseWarning)
    }
}

/// Вміст вікна: вивід блоками, рядок вводу з промптом і значком стратегії,
/// перемикач режиму виконання, пропозиція AI, історія команд з БД (↑↓ і ⌘Y),
/// розмір і фон вікна з профілю.
struct TerminalPaneView: View {
    @ObservedObject var theme: ThemeStore
    @ObservedObject var dispatcher: CommandDispatcher
    @ObservedObject var session: TerminalSession
    let databaseWarning: String?

    @StateObject private var window = WindowReference()
    @State private var input = ""
    @State private var historyItems: [String] = []
    @State private var historyIndex: Int?
    @State private var showsHistory = false

    var body: some View {
        let palette = theme.palette
        VStack(spacing: 0) {
            if let warning = databaseWarning ?? theme.lastError {
                Label(warning, systemImage: "exclamationmark.triangle.fill")
                    .font(.callout)
                    .foregroundStyle(.black)
                    .padding(8)
                    .frame(maxWidth: .infinity, alignment: .leading)
                    .background(Color.yellow)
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
        .background(WindowAccessor { window in
            self.window.window = window
            applyProfile(to: window)
        })
        .navigationTitle("PoshTerm — \(session.displayDirectory)")
        .toolbar { toolbarContent }
        .sheet(isPresented: $showsHistory) {
            HistoryView(repository: session.history) { command in
                input = command
            }
        }
        .onChange(of: theme.revision) { _, _ in
            if let window = window.window { applyProfile(to: window) }
        }
        .onChange(of: dispatcher.suggestion) { _, suggestion in
            // Пропозиція AI потрапляє в рядок вводу, але не виконується без Enter.
            if let suggestion { input = suggestion.command }
        }
        .onDisappear { session.shutdown() }
    }

    // MARK: - Рядок вводу

    /// Стратегія, яку диспетчер обере для поточного тексту (пропозиція AI — завжди PowerShell).
    private var pendingKind: ExecutionKind {
        if forcedKind(for: input) != nil { return .powershell }
        return dispatcher.strategy(for: input).kind
    }

    /// Довгий шлях у промпті скорочується до двох останніх папок, щоб не витісняти рядок вводу.
    private var shortPrompt: String {
        let directory = session.displayDirectory
        guard directory.count > 40 else { return session.prompt }
        let parts = directory.split(separator: "/")
        return "PS …/" + parts.suffix(2).joined(separator: "/") + ">"
    }

    private func promptBar(_ palette: SyntaxPalette) -> some View {
        HStack(spacing: 8) {
            StrategyBadge(kind: dispatcher.activeKind ?? pendingKind, palette: palette)
            Text(shortPrompt)
                .font(Font(palette.boldFont as CTFont))
                .foregroundStyle(Color(nsColor: palette.dimmed))
                .lineLimit(1)
                .fixedSize()
                .help(session.prompt)
            PromptField(text: $input,
                        font: palette.font,
                        textColor: palette.foreground,
                        placeholder: placeholder,
                        onSubmit: submit,
                        onHistory: navigateHistory,
                        onEscape: { input = ""; historyIndex = nil; dispatcher.dismissSuggestion() })
            if session.isBusy {
                ProgressView().controlSize(.small)
            }
            if session.state == .running {
                Button("Зупинити", systemImage: "stop.fill") { dispatcher.stop() }
                    .keyboardShortcut("c", modifiers: .control)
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
        case .starting: return "запуск PowerShell…"
        case .running: return "виконується… (⌃C — зупинити)"
        case .failed(let message): return "\(message) · ./файл і ?? AI працюють"
        case .idle:
            switch dispatcher.mode {
            case .auto: return "команда PowerShell · ./файл — запуск · ?? опис — AI · ↑↓ історія"
            case .powershell: return "команда PowerShell · ↑↓ історія · ⌘Y пошук в історії"
            case .executable: return "шлях до файлу й аргументи, напр. ./build.sh --release"
            case .ai: return "опишіть словами, що зробити, — AI запропонує команду"
            }
        }
    }

    @ToolbarContentBuilder
    private var toolbarContent: some ToolbarContent {
        ToolbarItem(placement: .navigation) {
            Picker("Режим", selection: $dispatcher.mode) {
                ForEach(ExecutionMode.allCases) { mode in
                    Text(mode.title).tag(mode)
                }
            }
            .pickerStyle(.segmented)
            .help("Стратегія виконання: Авто — за рядком, або закріплена")
        }
        ToolbarItemGroup {
            Button { session.clear() } label: {
                Label("Очистити", systemImage: "eraser")
            }
            .keyboardShortcut("k")
            .help("Очистити екран (⌘K)")

            Button { showsHistory = true } label: {
                Label("Історія", systemImage: "clock.arrow.circlepath")
            }
            .keyboardShortcut("y")
            .help("Історія команд з БД (⌘Y)")

            SettingsLink {
                Label("Налаштування", systemImage: "gearshape")
            }
            .help("Налаштування (⌘,)")
        }
    }

    // MARK: - Дії

    /// Пропозицію AI (навіть відредаговану) виконуємо в PowerShell, а не відправляємо знову в AI.
    private func forcedKind(for text: String) -> ExecutionKind? {
        guard dispatcher.suggestion != nil, !text.hasPrefix(AIAssistStrategy.prefix) else { return nil }
        return .powershell
    }

    private func submit() {
        let command = input
        let forced = forcedKind(for: command)
        guard !command.trimmingCharacters(in: .whitespaces).isEmpty,
              dispatcher.canRun(command, forcing: forced) else {
            NSSound.beep()
            return
        }
        let source: CommandSource = forced != nil && command == dispatcher.suggestion?.command ? .ai : .typed
        input = ""
        historyIndex = nil
        Task { await dispatcher.run(command, source: source, forcing: forced) }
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

    /// Розмір вікна в символах (колонки × рядки), фон і прозорість — з профілю в БД.
    private func applyProfile(to window: NSWindow) {
        let palette = theme.palette
        let profile = theme.profile
        let charWidth = ("M" as NSString).size(withAttributes: [.font: palette.font]).width
        let lineHeight = NSLayoutManager().defaultLineHeight(for: palette.font)
        let width = CGFloat(profile.columns) * charWidth + 2 * OutputView.inset + 16
        let height = CGFloat(profile.rows) * lineHeight + 2 * OutputView.inset + 46
        window.setContentSize(NSSize(width: width.rounded(.up), height: height.rounded(.up)))
        window.appearance = NSAppearance(named: palette.isDark ? .darkAqua : .aqua)
        window.isOpaque = profile.opacity >= 0.999
        window.backgroundColor = window.isOpaque ? palette.background : .clear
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
