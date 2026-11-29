import AppKit
import SwiftUI

/// Форма 1 — вікно терміналу: вивід блоками, рядок вводу з промптом,
/// історія команд з БД (↑↓ і ⌘Y), розмір і фон вікна з профілю.
struct TerminalWindowView: View {
    @ObservedObject private var theme: ThemeStore
    @StateObject private var session: TerminalSession
    @StateObject private var window = WindowReference()

    @State private var input = ""
    @State private var historyItems: [String] = []
    @State private var historyIndex: Int?
    @State private var showsHistory = false

    private let databaseWarning: String?

    init(environment: AppEnvironment) {
        _theme = ObservedObject(wrappedValue: environment.theme)
        _session = StateObject(wrappedValue: TerminalSession(history: environment.history))
        databaseWarning = environment.databaseWarning
    }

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
        .onDisappear { session.shutdown() }
    }

    // MARK: - Рядок вводу

    private func promptBar(_ palette: SyntaxPalette) -> some View {
        HStack(spacing: 8) {
            Text(session.prompt)
                .font(Font(palette.boldFont as CTFont))
                .foregroundStyle(Color(nsColor: palette.dimmed))
                .lineLimit(1)
                .fixedSize()
            PromptField(text: $input,
                        font: palette.font,
                        textColor: palette.foreground,
                        placeholder: placeholder,
                        onSubmit: submit,
                        onHistory: navigateHistory,
                        onEscape: { input = ""; historyIndex = nil })
            if session.isBusy {
                ProgressView().controlSize(.small)
            }
            if session.state == .running {
                Button("Зупинити", systemImage: "stop.fill") { session.stop() }
                    .keyboardShortcut("c", modifiers: .control)
                    .help("Перервати команду (⌃C)")
            }
        }
        .padding(.horizontal, OutputView.inset)
        .padding(.vertical, 8)
    }

    private var placeholder: String {
        switch session.state {
        case .starting: return "запуск PowerShell…"
        case .running: return "виконується… (⌃C — зупинити)"
        case .failed(let message): return message
        case .idle: return "введіть команду PowerShell · ↑↓ історія · ⌘Y пошук в історії"
        }
    }

    @ToolbarContentBuilder
    private var toolbarContent: some ToolbarContent {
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

    private func submit() {
        guard session.state == .idle else {
            NSSound.beep()
            return
        }
        let command = input
        input = ""
        historyIndex = nil
        session.run(command)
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
