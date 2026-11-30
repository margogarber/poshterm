import Foundation

/// Спільна основа локальних оболонок: постійний дочірній процес на цьому Mac (ЛР7, уточнено в ЛР8).
///
/// Тут живе весь «низькорівневий» протокол спілкування з оболонкою: запуск процесу, маркер кінця
/// команди, код виходу, поточна папка, ⌃C і реакція на завершення процесу. Сесія бачить лише події
/// `BackendEvent`. Чим відрізняються PowerShell і zsh (шлях, аргументи, як надрукувати маркер),
/// вирішують підкласи `LocalPwshBackend` і `LocalZshBackend`.
///
/// Кінець виводу команди визначається унікальним маркером: після команди в оболонку
/// надсилається рядок, що друкує маркер, ознаку успіху, код виходу і поточну папку.
@MainActor
class LocalShellBackend: SessionBackend {
    static let markerPrefix = "__POSHTERM_DONE_"

    var kind: BackendKind { .local }
    var dialect: ShellDialect { .powershell }
    var detail: String { shellURL?.path ?? L("оболонку не знайдено") }
    var homeDirectory: String { FileManager.default.homeDirectoryForCurrentUser.path }
    var onEvent: (@MainActor (BackendEvent) -> Void)?

    let shellURL: URL?

    private var process: PwshProcess?
    private var generation = 0
    private var pendingMarker: String?
    private var continuation: CheckedContinuation<CommandOutcome, Never>?
    private var isStarting = false
    private var interruptRequested = false

    init(shellURL: URL?) {
        self.shellURL = shellURL
    }

    var isReady: Bool { process != nil && !isStarting && continuation == nil }

    // MARK: - Точки розширення для підкласів (PowerShell, zsh, пісочниця)

    /// Аргументи запуску постійної сесії (команди читаються зі stdin).
    var launchArguments: [String] { PwshProcess.sessionArguments }

    /// Помилка, коли виконуваного файлу оболонки немає.
    func missingShellError() -> BackendError {
        BackendError(message: L("Оболонку не знайдено"))
    }

    /// Що надіслати одразу після запуску: привітання і маркер готовності.
    func startupScript(marker: String) -> String {
        preconditionFailure("startupScript(marker:) визначає підклас")
    }

    /// Команда користувача разом з рядком, що друкує маркер кінця.
    func commandScript(_ command: String, marker: String) -> String {
        preconditionFailure("commandScript(_:marker:) визначає підклас")
    }

    /// ⌃C для процесу оболонки.
    func sendInterrupt(to process: PwshProcess) {
        process.interrupt()
    }

    /// Папка запуску і змінні оточення. Підклас `SandboxPwshBackend` готує тут тимчасову папку.
    /// Папки, що зникла (після пісочниці чи демо), немає — тоді стартуємо в домашній.
    func prepareLaunch(in directory: String) throws -> (directory: String, environment: [String: String]) {
        var isFolder: ObjCBool = false
        let exists = FileManager.default.fileExists(atPath: directory, isDirectory: &isFolder) && isFolder.boolValue
        return (exists ? directory : homeDirectory, [:])
    }

    /// Викликається після остаточної зупинки — підклас прибирає за собою.
    func didStop() {}

    // MARK: - SessionBackend

    func start(in directory: String) throws {
        guard let shellURL else { throw missingShellError() }
        let launch = try prepareLaunch(in: directory)

        generation += 1
        let current = generation
        let process = PwshProcess(executableURL: shellURL, arguments: launchArguments)
        process.environmentOverrides = launch.environment

        // Колбеки приходять з фонових черг; на головну чергу переходимо зі збереженням порядку рядків.
        let lineHandler: @MainActor @Sendable (String, OutputStreamKind) -> Void = { [weak self] line, stream in
            guard let self, self.generation == current else { return }
            self.receive(line, from: stream)
        }
        let exitHandler: @MainActor @Sendable (Int32) -> Void = { [weak self] status in
            guard let self, self.generation == current else { return }
            self.processExited(status)
        }
        process.onLine = { line, stream in
            DispatchQueue.main.async { MainActor.assumeIsolated { lineHandler(line, stream) } }
        }
        process.onExit = { status in
            DispatchQueue.main.async { MainActor.assumeIsolated { exitHandler(status) } }
        }

        do {
            try process.start(in: URL(fileURLWithPath: launch.directory, isDirectory: true))
        } catch {
            throw BackendError(message: L("Не вдалося запустити %@: %@", shellURL.path, error.localizedDescription),
                               summary: L("Не вдалося запустити %@", shellURL.lastPathComponent))
        }

        self.process = process
        isStarting = true
        let marker = Self.newMarker()
        pendingMarker = marker
        process.send(startupScript(marker: marker))
    }

    func run(_ command: String) async -> CommandOutcome {
        guard let process, !isStarting, continuation == nil else {
            onEvent?(.output(L("%@ ще запускається, спробуйте за мить", dialect.title), isError: true))
            return CommandOutcome(exitCode: 127)
        }
        let marker = Self.newMarker()
        pendingMarker = marker
        interruptRequested = false
        return await withCheckedContinuation { continuation in
            self.continuation = continuation
            process.send(self.commandScript(command, marker: marker))
        }
    }

    /// ⌃C: SIGINT; якщо за 2 с оболонка не відповіла — процес завершується (сесія його перезапустить).
    func interrupt() {
        guard continuation != nil, let process else { return }
        interruptRequested = true
        sendInterrupt(to: process)
        let marker = pendingMarker
        Task { [weak self] in
            try? await Task.sleep(for: .seconds(2))
            guard let self, self.continuation != nil, self.pendingMarker == marker else { return }
            self.process?.terminate()
        }
    }

    func stop() {
        generation += 1
        process?.terminate()
        process = nil
        pendingMarker = nil
        isStarting = false
        resume(CommandOutcome(exitCode: 130))
        didStop()
    }

    // MARK: - Вивід pwsh

    private func receive(_ line: String, from stream: OutputStreamKind) {
        if stream == .stdout, let marker = pendingMarker, line.hasPrefix(marker) {
            complete(report: String(line.dropFirst(marker.count)))
            return
        }
        guard !line.hasPrefix(Self.markerPrefix) else { return }   // маркер перерваної команди
        onEvent?(.output(line, isError: stream == .stderr))
    }

    /// Рядок маркера має вигляд «<маркер> True 0 /Users/name/folder».
    private func complete(report: String) {
        let parts = report.dropFirst().split(separator: " ", maxSplits: 2, omittingEmptySubsequences: false)
        let succeeded = parts.count > 0 ? parts[0] == "True" : true
        let nativeCode = parts.count > 1 ? Int(parts[1]) ?? 0 : 0
        let directory = parts.count > 2 && !parts[2].isEmpty ? String(parts[2]) : nil
        pendingMarker = nil

        if isStarting {
            isStarting = false
            onEvent?(.ready(directory: directory ?? ""))
            return
        }
        var exitCode = nativeCode != 0 ? nativeCode : (succeeded ? 0 : 1)
        if interruptRequested {
            onEvent?(.output(L("Команду перервано (⌃C)."), isError: true))
            exitCode = 130
        }
        resume(CommandOutcome(exitCode: exitCode, directory: directory))
    }

    private func processExited(_ status: Int32) {
        process = nil
        pendingMarker = nil
        let duringStartup = isStarting
        isStarting = false
        if continuation != nil {
            onEvent?(.output(interruptRequested ? L("Команду перервано (⌃C).")
                                                : L("Процес %@ завершився (код %ld).", dialect.title, Int(status)),
                             isError: true))
            resume(CommandOutcome(exitCode: interruptRequested ? 130 : Int(status)))
        }
        onEvent?(.terminated(status: status, duringStartup: duringStartup))
    }

    private func resume(_ outcome: CommandOutcome) {
        let pending = continuation
        continuation = nil
        pending?.resume(returning: outcome)
    }

    // MARK: - Допоміжне

    static func newMarker() -> String {
        "\(markerPrefix)\(UUID().uuidString)__"
    }
}
