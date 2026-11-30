import Foundation

/// Конкретна реалізація 1: постійний процес PowerShell 7 на цьому Mac.
///
/// Тут живе весь «низькорівневий» протокол спілкування з pwsh, який до ЛР7 був частиною
/// `TerminalSession`: запуск процесу, маркер кінця команди, `$?` / `$LASTEXITCODE`, поточна папка,
/// ⌃C і реакція на завершення процесу. Сесія тепер бачить лише події `BackendEvent`.
///
/// Кінець виводу команди визначається унікальним маркером: після команди в pwsh
/// надсилається рядок, що друкує маркер, `$?`, `$LASTEXITCODE` і поточну папку.
@MainActor
class LocalPwshBackend: SessionBackend {
    static let markerPrefix = "__POSHTERM_DONE_"

    var kind: BackendKind { .local }
    var detail: String { pwshURL?.path ?? "pwsh не знайдено" }
    var homeDirectory: String { FileManager.default.homeDirectoryForCurrentUser.path }
    var onEvent: (@MainActor (BackendEvent) -> Void)?

    let pwshURL: URL?

    private var process: PwshProcess?
    private var generation = 0
    private var pendingMarker: String?
    private var continuation: CheckedContinuation<CommandOutcome, Never>?
    private var isStarting = false
    private var interruptRequested = false

    init(pwshURL: URL? = PwshProcess.locate()) {
        self.pwshURL = pwshURL
    }

    var isReady: Bool { process != nil && !isStarting && continuation == nil }

    // MARK: - Точки розширення для підкласів (пісочниця)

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
        guard let pwshURL else {
            throw BackendError(message: "PowerShell 7 не знайдено. Встановіть: brew install --cask powershell "
                                        + "або перемкніть бекенд на «Демо без pwsh»",
                               summary: "PowerShell 7 (pwsh) не знайдено")
        }
        let launch = try prepareLaunch(in: directory)

        generation += 1
        let current = generation
        let process = PwshProcess(executableURL: pwshURL)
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
            throw BackendError(message: "Не вдалося запустити \(pwshURL.path): \(error.localizedDescription)",
                               summary: "Не вдалося запустити pwsh")
        }

        self.process = process
        isStarting = true
        let marker = Self.newMarker()
        pendingMarker = marker
        process.send("""
            if ($PSStyle) { $PSStyle.OutputRendering = 'PlainText' }
            $ProgressPreference = 'SilentlyContinue'
            "PowerShell $($PSVersionTable.PSVersion) · $([System.Runtime.InteropServices.RuntimeInformation]::OSDescription)"
            \(Self.markerCommand(marker))

            """)
    }

    func run(_ command: String) async -> CommandOutcome {
        guard let process, !isStarting, continuation == nil else {
            onEvent?(.output("PowerShell ще запускається, спробуйте за мить", isError: true))
            return CommandOutcome(exitCode: 127)
        }
        let marker = Self.newMarker()
        pendingMarker = marker
        interruptRequested = false
        return await withCheckedContinuation { continuation in
            self.continuation = continuation
            process.send("$global:LASTEXITCODE = 0; \(command)\n\(Self.markerCommand(marker))\n")
        }
    }

    /// ⌃C: SIGINT; якщо за 2 с pwsh не відповів — процес завершується (сесія його перезапустить).
    func interrupt() {
        guard continuation != nil, let process else { return }
        interruptRequested = true
        process.interrupt()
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
            onEvent?(.output("Команду перервано (⌃C).", isError: true))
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
            onEvent?(.output(interruptRequested ? "Команду перервано (⌃C)."
                                                : "Процес pwsh завершився (код \(status)).",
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

    /// `$?` стоїть першим: будь-який підвираз `$( )` у рядку змінив би його значення.
    static func markerCommand(_ marker: String) -> String {
        "\"\(marker) $? $LASTEXITCODE $((Get-Location).Path)\""
    }
}
