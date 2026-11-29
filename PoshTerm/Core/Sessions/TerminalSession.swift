import Foundation
import Combine

/// Один рядок виводу команди.
struct OutputLine: Equatable, Sendable {
    var text: String
    var isError: Bool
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

/// Сесія PowerShell для одного вікна: надсилає команди в pwsh, збирає вивід у блоки
/// і записує кожну команду в історію через `HistoryRepository`.
///
/// Кінець виводу команди визначається унікальним маркером: після команди в pwsh
/// надсилається рядок, що друкує маркер, `$?`, `$LASTEXITCODE` і поточну папку.
@MainActor
final class TerminalSession: ObservableObject {
    @Published private(set) var blocks: [OutputBlock] = []
    @Published private(set) var state: SessionState = .starting
    @Published private(set) var workingDirectory: String

    let history: any HistoryRepository

    private let pwshURL: URL?
    private var process: PwshProcess?
    private var generation = 0
    private var pendingMarker: String?
    private var pendingHistoryId: Int64?
    private var isStartup = false
    private var interruptRequested = false
    private var restartsInRow = 0

    static let markerPrefix = "__POSHTERM_DONE_"
    static let maxLinesPerBlock = 5_000
    static let clearCommands: Set<String> = ["clear", "cls", "clear-host"]

    init(history: any HistoryRepository,
         directory: String = FileManager.default.homeDirectoryForCurrentUser.path,
         pwshURL: URL? = PwshProcess.locate()) {
        self.history = history
        self.workingDirectory = directory
        self.pwshURL = pwshURL
        start()
    }

    var displayDirectory: String { Self.abbreviate(workingDirectory) }
    var prompt: String { "PS \(displayDirectory)>" }
    var isBusy: Bool { state == .running || state == .starting }

    // MARK: - Життєвий цикл процесу

    func start() {
        guard let pwshURL else {
            state = .failed("PowerShell 7 (pwsh) не знайдено")
            blocks.append(.system("PowerShell 7 не знайдено. Встановіть: brew install --cask powershell",
                                  isError: true))
            return
        }

        generation += 1
        let current = generation
        let process = PwshProcess(executableURL: pwshURL)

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
            try process.start(in: URL(fileURLWithPath: workingDirectory, isDirectory: true))
        } catch {
            state = .failed("Не вдалося запустити pwsh: \(error.localizedDescription)")
            blocks.append(.system("Не вдалося запустити \(pwshURL.path): \(error.localizedDescription)",
                                  isError: true))
            return
        }

        self.process = process
        state = .starting
        isStartup = true
        let marker = Self.newMarker()
        pendingMarker = marker
        blocks.append(.system("PoshTerm · \(pwshURL.path)"))
        process.send("""
            if ($PSStyle) { $PSStyle.OutputRendering = 'PlainText' }
            $ProgressPreference = 'SilentlyContinue'
            "PowerShell $($PSVersionTable.PSVersion) · $([System.Runtime.InteropServices.RuntimeInformation]::OSDescription)"
            \(Self.markerCommand(marker))

            """)
    }

    /// Закриття вікна: процес завершується, перезапуску немає.
    func shutdown() {
        generation += 1
        process?.terminate()
        process = nil
        pendingMarker = nil
    }

    // MARK: - Команди

    func run(_ rawCommand: String, source: CommandSource = .typed) {
        let command = rawCommand.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !command.isEmpty, state == .idle, let process else { return }

        // 1. Запис в історію (INSERT) — ще до виконання, щоб команда не загубилась при збої.
        var entry = HistoryEntry(command: command, workingDirectory: workingDirectory, source: source)
        do {
            try history.save(&entry)
        } catch {
            blocks.append(.system("Не вдалося зберегти команду в історію: \(error.localizedDescription)",
                                  isError: true))
        }

        if Self.clearCommands.contains(command.lowercased()) {
            blocks.removeAll()
            if let id = entry.id { try? history.finish(id: id, exitCode: 0, durationMs: 0) }
            return
        }

        // 2. Новий блок виводу і відправка в pwsh разом із маркером кінця.
        blocks.append(OutputBlock(command: command, directory: displayDirectory))
        let marker = Self.newMarker()
        pendingMarker = marker
        pendingHistoryId = entry.id
        interruptRequested = false
        state = .running
        process.send("$global:LASTEXITCODE = 0; \(command)\n\(Self.markerCommand(marker))\n")
    }

    /// ⌃C: SIGINT; якщо за 2 с pwsh не відповів — процес завершується і перезапускається.
    func stop() {
        guard state == .running, let process else { return }
        interruptRequested = true
        process.interrupt()
        let marker = pendingMarker
        Task { [weak self] in
            try? await Task.sleep(for: .seconds(2))
            guard let self, self.state == .running, self.pendingMarker == marker else { return }
            self.process?.terminate()
        }
    }

    func clear() {
        blocks.removeAll()
    }

    /// Команди для стрілок ↑↓: з БД, новіші першими, без підряд однакових.
    func recentCommands(limit: Int = 200) -> [String] {
        let entries = (try? history.recent(limit: limit)) ?? []
        var result: [String] = []
        for entry in entries where result.last != entry.command {
            result.append(entry.command)
        }
        return result
    }

    // MARK: - Вивід pwsh

    private func receive(_ line: String, from stream: OutputStreamKind) {
        if stream == .stdout, let marker = pendingMarker, line.hasPrefix(marker) {
            complete(report: String(line.dropFirst(marker.count)))
            return
        }
        guard !line.hasPrefix(Self.markerPrefix) else { return }   // маркер перерваної команди
        appendLine(OutputLine(text: line, isError: stream == .stderr))
    }

    private func appendLine(_ line: OutputLine) {
        if blocks.isEmpty { blocks.append(.system("")) }
        let last = blocks.count - 1
        guard blocks[last].lines.count < Self.maxLinesPerBlock else { return }
        blocks[last].lines.append(line)
    }

    /// Рядок маркера має вигляд «<маркер> True 0 /Users/name/folder».
    private func complete(report: String) {
        let parts = report.dropFirst().split(separator: " ", maxSplits: 2, omittingEmptySubsequences: false)
        let succeeded = parts.count > 0 ? parts[0] == "True" : true
        let nativeCode = parts.count > 1 ? Int(parts[1]) ?? 0 : 0
        if parts.count > 2, !parts[2].isEmpty { workingDirectory = String(parts[2]) }
        pendingMarker = nil
        restartsInRow = 0

        if isStartup {
            isStartup = false
            state = .idle
            return
        }
        var exitCode = nativeCode != 0 ? nativeCode : (succeeded ? 0 : 1)
        if interruptRequested {
            appendLine(OutputLine(text: "Команду перервано (⌃C).", isError: true))
            exitCode = 130
        }
        finishCurrentBlock(exitCode: exitCode)
        state = .idle
    }

    /// 3. Результат команди — в блок на екрані і в БД (UPDATE history_entry).
    private func finishCurrentBlock(exitCode: Int) {
        guard let index = blocks.lastIndex(where: { $0.isRunning }) else { return }
        let duration = Int(Date().timeIntervalSince(blocks[index].startedAt) * 1000)
        blocks[index].exitCode = exitCode
        blocks[index].durationMs = duration
        blocks[index].lines = Self.trimBlankEdges(blocks[index].lines)
        if let id = pendingHistoryId {
            do {
                try history.finish(id: id, exitCode: exitCode, durationMs: duration)
            } catch {
                blocks[index].lines.append(OutputLine(text: "Не вдалося оновити історію: \(error.localizedDescription)",
                                                      isError: true))
            }
        }
        pendingHistoryId = nil
    }

    private func processExited(_ status: Int32) {
        process = nil
        pendingMarker = nil
        if isStartup {
            isStartup = false
            restartsInRow += 1
        }
        if state == .running {
            appendLine(OutputLine(text: interruptRequested ? "Команду перервано (⌃C)."
                                                           : "Процес pwsh завершився (код \(status)).",
                                  isError: true))
            finishCurrentBlock(exitCode: interruptRequested ? 130 : Int(status))
        }
        guard restartsInRow < 3 else {
            state = .failed("pwsh завершується одразу після запуску")
            blocks.append(.system("pwsh завершується одразу після запуску. Перевірте: pwsh -v", isError: true))
            return
        }
        blocks.append(.system("Сесію PowerShell перезапущено"))
        start()
    }

    // MARK: - Допоміжне

    static func newMarker() -> String {
        "\(markerPrefix)\(UUID().uuidString)__"
    }

    /// `$?` стоїть першим: будь-який підвираз `$( )` у рядку змінив би його значення.
    static func markerCommand(_ marker: String) -> String {
        "\"\(marker) $? $LASTEXITCODE $((Get-Location).Path)\""
    }

    static func abbreviate(_ path: String) -> String {
        let home = FileManager.default.homeDirectoryForCurrentUser.path
        if path == home { return "~" }
        if path.hasPrefix(home + "/") { return "~" + path.dropFirst(home.count) }
        return path
    }

    static func trimBlankEdges(_ lines: [OutputLine]) -> [OutputLine] {
        let isBlank: (OutputLine) -> Bool = { $0.text.trimmingCharacters(in: .whitespaces).isEmpty }
        guard let first = lines.firstIndex(where: { !isBlank($0) }),
              let last = lines.lastIndex(where: { !isBlank($0) }) else { return [] }
        return Array(lines[first...last])
    }
}
