import Foundation
import Combine

/// Один рядок виводу команди.
struct OutputLine: Equatable, Sendable {
    var text: String
    var isError: Bool
    /// Курсова: кольори ANSI з виводу утиліти (escape-послідовності з тексту вже прибрано).
    var styles: [AnsiSpan] = []

    init(text: String, isError: Bool, styles: [AnsiSpan] = []) {
        self.text = text
        self.isError = isError
        self.styles = styles
    }

    /// Рядок від оболонки: escape-послідовності ANSI перетворюються на кольори.
    init(ansi raw: String, isError: Bool) {
        let parsed = AnsiParser.parse(raw)
        self.init(text: parsed.text, isError: isError, styles: parsed.spans)
    }
}

/// Блок виводу: команда, її вивід, код виходу, час і тривалість.
/// Так попередній вивід не губиться серед наступного і видно, що саме сталося.
struct OutputBlock: Identifiable, Equatable, Sendable {
    let id = UUID()
    var command: String
    var directory: String
    var lines: [OutputLine] = []
    var startedAt = Date()
    var exitCode: Int?
    var durationMs: Int?
    var isSystem = false
    /// Якою стратегією виконано (лаба 4).
    var kind: ExecutionKind = .powershell
    /// Мова оболонки (ЛР8): за нею обирається лексер для підсвічування і вигляд промпту.
    var dialect: ShellDialect = .powershell

    /// Чим виконано — для підсумкового рядка блоку: «PowerShell», «zsh», «AI-помічник»…
    var engineTitle: String { kind == .powershell ? dialect.title : kind.title }

    var isRunning: Bool { !isSystem && exitCode == nil }

    /// Службове повідомлення терміналу (не команда користувача).
    static func system(_ text: String, isError: Bool = false) -> OutputBlock {
        OutputBlock(command: "", directory: "",
                    lines: text.isEmpty ? [] : [OutputLine(text: text, isError: isError)],
                    isSystem: true)
    }
}

enum SessionState: Equatable, Sendable {
    case starting
    case idle
    case running
    case failed(String)
}

/// Абстракція патерну «Міст» (ЛР7): сесія терміналу так, як її бачить користувач, —
/// блоки виводу, стан, поточна папка, промпт, історія команд.
///
/// Де саме виконуються команди, сесія не знає: вона тримає посилання на реалізацію
/// `backend: SessionBackend` («міст») і отримує від неї лише події `BackendEvent`.
/// До ЛР7 тут був увесь код роботи з процесом pwsh; тепер він у `LocalPwshBackend`.
///
/// Як поводитися з історією, вирішують уточнені абстракції (Refined Abstraction):
/// `InteractiveSession` пише кожну команду в БД, `PrivateSession` — нічого не зберігає.
/// Базовий клас у Swift не можна оголосити абстрактним, тож його «абстрактні» методи
/// (`recordStart`, `recordFinish`, `recentCommands`) мають порожні реалізації.
///
/// Для патерну «Стратегія» (лаба 4) сесія надає два вузькі інтерфейси:
/// `ExecutionOutput` (куди писати вивід будь-якої стратегії) і `PowerShellHost`
/// (виконати рядок у бекенді).
@MainActor
class TerminalSession: ObservableObject {
    @Published private(set) var blocks: [OutputBlock] = []
    @Published private(set) var state: SessionState = .starting
    @Published private(set) var workingDirectory: String
    /// Різновид поточного бекенду — для меню й заголовка панелі.
    @Published private(set) var backendKind: BackendKind

    let history: any HistoryRepository
    /// Міст до реалізації.
    private(set) var backend: any SessionBackend

    private var activeBlockId: UUID?
    private var activeHistoryId: Int64?
    private var isStartup = false
    private var failure: String?
    /// Бекенд зараз виконує команду PowerShell-стратегії.
    private var backendBusy = false
    private var restartsInRow = 0
    /// Іде повторне підключення всередині блоку команди (ЛР9).
    private var isReconnecting = false

    static let maxLinesPerBlock = 5_000
    static let clearCommands: Set<String> = ["clear", "cls", "clear-host"]

    init(history: any HistoryRepository,
         directory: String = FileManager.default.homeDirectoryForCurrentUser.path,
         backend: any SessionBackend) {
        self.history = history
        self.workingDirectory = directory
        self.backend = backend
        self.backendKind = backend.kind
        attach(backend)
        start()
        if let greeting { blocks.append(.system(greeting)) }
    }

    // MARK: - Те, що визначають уточнені абстракції

    /// Записати початок команди. Повертає ідентифікатор запису для `recordFinish`.
    func recordStart(_ command: String, source: CommandSource) -> Int64? { nil }
    /// Записати результат команди.
    func recordFinish(id: Int64, exitCode: Int, durationMs: Int) {}
    /// Команди для стрілок ↑↓, новіші першими.
    func recentCommands(limit: Int = 200) -> [String] { [] }
    /// Службовий рядок, який сесія показує після запуску.
    var greeting: String? { nil }
    /// Приватна сесія (значок у вкладці).
    var isPrivate: Bool { false }

    // MARK: - Стан

    var displayDirectory: String { Self.abbreviate(workingDirectory, home: backend.homeDirectory) }
    /// Мова команд поточного бекенду (ЛР8).
    var dialect: ShellDialect { backend.dialect }
    var prompt: String { dialect.prompt(displayDirectory) }
    var isBusy: Bool { state == .running || state == .starting }
    /// Зараз виконується блок (будь-якою стратегією).
    var isExecuting: Bool { activeBlockId != nil }
    /// Бекенд запущено і він чекає на команду.
    var isPwshReady: Bool { backend.isReady && !isStartup }
    var backendDetail: String { backend.detail }
    /// ЛР9: сервер був недоступний — наступна команда спробує під'єднатися знову.
    var canReconnect: Bool { failure != nil && !isStartup && !isExecuting && backendKind.isRemote }

    /// Стан виводиться з прапорців, щоб жодна стратегія не залишила його неузгодженим.
    private func refreshState() {
        if activeBlockId != nil {
            state = .running
        } else if isStartup {
            state = .starting
        } else if let failure {
            state = .failed(failure)
        } else {
            state = .idle
        }
    }

    // MARK: - Життєвий цикл бекенду

    private func attach(_ backend: any SessionBackend) {
        backend.onEvent = { [weak self] event in self?.handle(event) }
    }

    func start() {
        do {
            try backend.start(in: workingDirectory)
        } catch {
            let message = (error as? BackendError)?.message ?? error.localizedDescription
            failure = (error as? BackendError)?.summary ?? message
            isStartup = false
            refreshState()
            blocks.append(.system(message, isError: true))
            return
        }
        isStartup = true
        failure = nil
        refreshState()
        blocks.append(.system("PoshTerm · \(backend.detail)"))
    }

    /// Закриття панелі: бекенд зупиняється, перезапуску немає.
    func shutdown() {
        backend.onEvent = nil
        backend.stop()
        isStartup = false
    }

    /// Головна можливість мосту: замінити реалізацію під час роботи.
    /// Блоки виводу, історія і вигляд панелі лишаються ті самі.
    @discardableResult
    func switchBackend(to newBackend: any SessionBackend) -> Bool {
        guard !isExecuting, newBackend !== backend else { return false }
        backend.onEvent = nil
        backend.stop()
        backend = newBackend
        backendKind = newBackend.kind
        attach(newBackend)
        restartsInRow = 0
        blocks.append(.system(L("Бекенд сесії: %@ — %@", newBackend.kind.title, newBackend.kind.summary)))
        start()
        return true
    }

    private func handle(_ event: BackendEvent) {
        switch event {
        case .ready(let directory):
            if !directory.isEmpty { workingDirectory = directory }
            // Після :attach (ЛР9) бекенд дізнається оболонку сесії лише від сервера.
            if backendKind != backend.kind { backendKind = backend.kind }
            isStartup = false
            failure = nil
            restartsInRow = 0
            refreshState()
        case .output(let text, let isError):
            receive(OutputLine(ansi: text, isError: isError))
        case .terminated(_, let duringStartup):
            backendTerminated(duringStartup: duringStartup)
        case .unavailable(let message):
            isStartup = false
            failure = message
            refreshState()
            if isReconnecting {
                break                     // текст покаже runInPwsh разом з помилкою команди
            } else if backendBusy || activeBlockId != nil {
                appendLine(OutputLine(text: message, isError: true))
            } else {
                blocks.append(.system(message, isError: true))
            }
        }
    }

    private func backendTerminated(duringStartup: Bool) {
        if duringStartup || isStartup {
            isStartup = false
            restartsInRow += 1
        }
        refreshState()
        guard restartsInRow < 3 else {
            failure = L("%@ завершується одразу після запуску", dialect.title)
            refreshState()
            blocks.append(.system(L("%@ завершується одразу після запуску. Перевірте: %@", dialect.title, backend.detail),
                                  isError: true))
            return
        }
        blocks.append(.system(L("Сесію %@ перезапущено", dialect.title)))
        start()
    }

    // MARK: - Блоки виводу (спільні для всіх стратегій)

    /// Відкриває блок для рядка і записує його в історію — ще до виконання,
    /// щоб команда не загубилась при збої.
    func beginBlock(_ command: String, kind: ExecutionKind, source: CommandSource, recordInHistory: Bool) {
        let historyId = recordInHistory ? recordStart(command, source: source) : nil
        var block = OutputBlock(command: command, directory: displayDirectory)
        block.kind = kind
        block.dialect = dialect
        blocks.append(block)
        activeBlockId = block.id
        activeHistoryId = historyId
        refreshState()
    }

    /// Результат — у блок на екрані і в історію.
    func endBlock(exitCode: Int) {
        defer {
            activeBlockId = nil
            activeHistoryId = nil
            refreshState()
        }
        guard let id = activeBlockId, let index = blocks.firstIndex(where: { $0.id == id }) else { return }
        let duration = Int(Date().timeIntervalSince(blocks[index].startedAt) * 1000)
        blocks[index].exitCode = exitCode
        blocks[index].durationMs = duration
        blocks[index].lines = Self.trimBlankEdges(blocks[index].lines)
        if let historyId = activeHistoryId {
            recordFinish(id: historyId, exitCode: exitCode, durationMs: duration)
        }
    }

    /// `clear`, `cls`, `Clear-Host`: екран очищується без звернення до бекенду.
    func clearScreen(recording command: String) {
        if let id = recordStart(command, source: .typed) {
            recordFinish(id: id, exitCode: 0, durationMs: 0)
        }
        blocks.removeAll()
    }

    func clear() {
        blocks.removeAll()
    }

    /// Скасування очищення (ЛР5, `ClearScreenCommand`): прибрані блоки повертаються
    /// перед тими, що з'явились після очищення.
    func restore(blocks saved: [OutputBlock]) {
        let present = Set(blocks.map(\.id))
        blocks = saved.filter { !present.contains($0.id) } + blocks
    }

    /// Вбудована команда ЛР8 (`:theme dark`): готовий блок з її виводом і кодом,
    /// у історії — як звичайна команда.
    func appendDirectiveBlock(_ command: String, lines: [OutputLine], exitCode: Int) {
        beginBlock(command, kind: .directive, source: .typed, recordInHistory: true)
        for line in lines { appendLine(line) }
        endBlock(exitCode: exitCode)
    }

    /// Службове повідомлення окремим блоком (для уточнених абстракцій).
    func notice(_ text: String, isError: Bool = false) {
        blocks.append(.system(text, isError: isError))
    }

    // MARK: - PowerShellHost: виконання в бекенді

    func runInPwsh(_ command: String) async -> Int {
        // ЛР9: сервер міг бути не запущений — з наступною командою пробуємо під'єднатися ще раз.
        if !isPwshReady, failure != nil, !isStartup, backendKind.isRemote {   // див. canReconnect
            await reconnect()
        }
        guard isPwshReady else {
            appendLine(OutputLine(text: failure ?? L("Сесія ще запускається, спробуйте за мить"), isError: true))
            return 127
        }
        backendBusy = true
        let outcome = await backend.run(command)
        backendBusy = false
        if let directory = outcome.directory, !directory.isEmpty { workingDirectory = directory }
        return outcome.exitCode
    }

    /// Повторний запуск бекенду всередині блоку команди: чекаємо готовності до 5 с.
    private func reconnect() async {
        appendLine(OutputLine(text: L("Повторне підключення: %@…", backend.detail), isError: false))
        isReconnecting = true
        backendBusy = true                // вивід запуску — у блок цієї команди
        defer {
            isReconnecting = false
            backendBusy = false
        }
        do {
            try backend.start(in: workingDirectory)
        } catch {
            failure = (error as? BackendError)?.summary ?? error.localizedDescription
            return
        }
        failure = nil
        isStartup = true
        for _ in 0..<50 where isStartup {
            try? await Task.sleep(for: .milliseconds(100))
        }
        if isStartup {
            isStartup = false
            failure = failure ?? L("%@ не відповідає", backend.detail)
        }
    }

    func interruptPwsh() {
        guard backendBusy else { return }
        backend.interrupt()
    }

    // MARK: - ExecutionOutput

    func write(_ line: String, isError: Bool) {
        appendLine(OutputLine(text: line, isError: isError))
    }

    // MARK: - Вивід

    private func receive(_ output: OutputLine) {
        if !backendBusy, activeBlockId != nil {
            // Бекенд пише щось поза командою (напр. при запуску), а блок зараз належить іншій стратегії.
            if blocks.last?.isSystem != true { blocks.append(.system("")) }
            blocks[blocks.count - 1].lines.append(output)
        } else {
            appendLine(output)
        }
    }

    /// Рядок іде в блок, що виконується; якщо такого немає — в останній блок.
    private func appendLine(_ line: OutputLine) {
        if blocks.isEmpty { blocks.append(.system("")) }
        var index = blocks.count - 1
        if let id = activeBlockId, let active = blocks.lastIndex(where: { $0.id == id }) { index = active }
        guard blocks[index].lines.count < Self.maxLinesPerBlock else { return }
        blocks[index].lines.append(line)
    }

    // MARK: - Допоміжне

    static func abbreviate(_ path: String,
                           home: String = FileManager.default.homeDirectoryForCurrentUser.path) -> String {
        if path == home { return "~" }
        if path.hasPrefix(home + "/") { return "~" + path.dropFirst(home.count) }
        return path
    }

    /// Без підряд однакових команд (для ↑↓).
    static func collapsingRepeats<S: Sequence<String>>(_ commands: S) -> [String] {
        var result: [String] = []
        for command in commands where result.last != command {
            result.append(command)
        }
        return result
    }

    static func trimBlankEdges(_ lines: [OutputLine]) -> [OutputLine] {
        let isBlank: (OutputLine) -> Bool = { $0.text.trimmingCharacters(in: .whitespaces).isEmpty }
        guard let first = lines.firstIndex(where: { !isBlank($0) }),
              let last = lines.lastIndex(where: { !isBlank($0) }) else { return [] }
        return Array(lines[first...last])
    }
}

extension TerminalSession: ExecutionOutput, PowerShellHost {}
