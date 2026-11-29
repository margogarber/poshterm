import Foundation

/// Стратегія 2: запуск виконуваного файлу (пункт ТЗ «Запуск виконуваних файлів»).
///
/// Файл запускається окремим дочірнім процесом поза сесією pwsh: зі своїми аргументами,
/// у поточній папці терміналу, з власним кодом виходу. Застосунки `.app` відкриваються
/// через `open`, скрипти без біта виконання — відповідним інтерпретатором.
@MainActor
final class ExecutableStrategy: ExecutionStrategy {
    let kind: ExecutionKind = .executable

    /// Що саме і як запускаємо.
    struct LaunchPlan: Equatable, Sendable {
        var executable: URL
        var arguments: [String]
        /// Рядок для користувача: «/bin/zsh ./build.sh».
        var summary: String
    }

    struct LaunchError: Error, Equatable {
        var message: String
        var exitCode: Int
    }

    /// Скрипти, які можна запустити навіть без `chmod +x`.
    static let interpreters: [String: [String]] = [
        "sh": ["/bin/sh"],
        "zsh": ["/bin/zsh"],
        "bash": ["/bin/bash"],
        "command": ["/bin/zsh"],
        "py": ["/usr/bin/env", "python3"],
        "rb": ["/usr/bin/env", "ruby"],
        "ps1": [PwshProcess.locate()?.path ?? "/opt/homebrew/bin/pwsh", "-NoLogo", "-NoProfile", "-File"],
    ]

    private var running: PwshProcess?
    private var interrupted = false

    init() {}

    // MARK: - ExecutionStrategy

    /// У режимі «Авто» — рядок, що починається зі шляху (`./`, `../`, `/`, `~/` або `*.app`)
    /// до наявного файлу, який можна запустити.
    func canHandle(_ input: String, in directory: String) -> Bool {
        guard let first = Self.split(input).first, Self.looksLikePath(first) else { return false }
        return (try? Self.plan(for: input, in: directory).get()) != nil
    }

    func execute(_ request: ExecutionRequest, output: any ExecutionOutput) async -> ExecutionResult {
        let plan: LaunchPlan
        switch Self.plan(for: request.input, in: request.workingDirectory) {
        case .success(let value):
            plan = value
        case .failure(let error):
            output.write(error.message, isError: true)
            return ExecutionResult(exitCode: error.exitCode)
        }

        output.write("▶ окремий процес: \(plan.summary)", isError: false)
        let process = PwshProcess(executableURL: plan.executable, arguments: plan.arguments)
        let completion = ProcessCompletion()

        // Колбеки приходять з фонових черг; рядки і події закриття йдуть на головну чергу по порядку.
        let lineHandler: @MainActor @Sendable (String, OutputStreamKind) -> Void = { line, stream in
            output.write(line, isError: stream == .stderr)
        }
        let closeHandler: @MainActor @Sendable () -> Void = { completion.streamClosed() }
        let exitHandler: @MainActor @Sendable (Int32) -> Void = { status in completion.exited(status) }
        process.onLine = { line, stream in
            DispatchQueue.main.async { MainActor.assumeIsolated { lineHandler(line, stream) } }
        }
        process.onClose = { _ in
            DispatchQueue.main.async { MainActor.assumeIsolated { closeHandler() } }
        }
        process.onExit = { status in
            DispatchQueue.main.async { MainActor.assumeIsolated { exitHandler(status) } }
        }

        do {
            try process.start(in: URL(fileURLWithPath: request.workingDirectory, isDirectory: true))
        } catch {
            output.write("Не вдалося запустити \(plan.executable.path): \(error.localizedDescription)", isError: true)
            return ExecutionResult(exitCode: 126)
        }
        process.closeInput()        // програма не чекатиме вводу з клавіатури
        running = process
        interrupted = false

        let status = await completion.wait()
        running = nil
        if interrupted {
            output.write("Процес перервано (⌃C).", isError: true)
            return ExecutionResult(exitCode: 130)
        }
        return ExecutionResult(exitCode: Int(status))
    }

    func cancel() {
        guard let running else { return }
        interrupted = true
        running.interrupt()
        Task { [weak self] in
            try? await Task.sleep(for: .seconds(2))
            self?.running?.terminate()
        }
    }

    // MARK: - Розбір рядка

    static func looksLikePath(_ token: String) -> Bool {
        token.hasPrefix("./") || token.hasPrefix("../") || token.hasPrefix("/")
            || token.hasPrefix("~/") || token.hasSuffix(".app") || token.hasSuffix(".app/")
    }

    /// Абсолютний шлях: `~` → домашня папка, відносний — від поточної папки сесії.
    static func resolve(_ token: String, in directory: String) -> URL {
        let expanded = (token as NSString).expandingTildeInPath
        if expanded.hasPrefix("/") { return URL(fileURLWithPath: expanded).standardizedFileURL }
        return URL(fileURLWithPath: expanded, relativeTo: URL(fileURLWithPath: directory, isDirectory: true))
            .standardizedFileURL
    }

    /// Як запустити рядок «шлях аргументи…».
    static func plan(for input: String, in directory: String) -> Result<LaunchPlan, LaunchError> {
        let tokens = split(input)
        guard let first = tokens.first else {
            return .failure(LaunchError(message: "Вкажіть шлях до файлу, напр. ./script.sh", exitCode: 2))
        }
        let arguments = Array(tokens.dropFirst())
        let url = resolve(first, in: directory)
        let path = url.path
        let fileManager = FileManager.default
        var isDirectory: ObjCBool = false

        guard fileManager.fileExists(atPath: path, isDirectory: &isDirectory) else {
            return .failure(LaunchError(message: "Файл не знайдено: \(path)", exitCode: 127))
        }

        if isDirectory.boolValue {
            guard url.pathExtension == "app" else {
                return .failure(LaunchError(message: "\(path) — це папка, а не виконуваний файл", exitCode: 126))
            }
            // Застосунок macOS: відкриваємо через open, як подвійне клацання у Finder.
            var openArguments = ["-a", path]
            if !arguments.isEmpty { openArguments += ["--args"] + arguments }
            return .success(LaunchPlan(executable: URL(fileURLWithPath: "/usr/bin/open"),
                                       arguments: openArguments,
                                       summary: "open -a \(url.lastPathComponent)"))
        }

        if fileManager.isExecutableFile(atPath: path) {
            return .success(LaunchPlan(executable: url, arguments: arguments,
                                       summary: ([first] + arguments).joined(separator: " ")))
        }

        if let interpreter = interpreters[url.pathExtension.lowercased()] {
            var launchArguments = Array(interpreter.dropFirst())
            launchArguments.append(path)
            launchArguments.append(contentsOf: arguments)
            var shown = [URL(fileURLWithPath: interpreter[0]).lastPathComponent]
            shown.append(contentsOf: interpreter.dropFirst())
            shown.append(first)
            shown.append(contentsOf: arguments)
            return .success(LaunchPlan(executable: URL(fileURLWithPath: interpreter[0]),
                                       arguments: launchArguments,
                                       summary: shown.joined(separator: " ")))
        }

        return .failure(LaunchError(message: "Файл не є виконуваним: \(path). Дозвольте запуск: chmod +x \(first)",
                                    exitCode: 126))
    }

    /// Розбиває рядок на слова як shell: лапки '…' і "…", пробіл після `\` не розділяє слова.
    static func split(_ input: String) -> [String] {
        var tokens: [String] = []
        var current = ""
        var hasToken = false
        var quote: Character?
        var escaped = false

        for character in input {
            if escaped {
                current.append(character)
                escaped = false
                continue
            }
            if character == "\\" && quote != "'" {
                escaped = true
                hasToken = true
                continue
            }
            if let open = quote {
                if character == open { quote = nil } else { current.append(character) }
                continue
            }
            if character == "'" || character == "\"" {
                quote = character
                hasToken = true
            } else if character.isWhitespace {
                if hasToken { tokens.append(current) }
                current = ""
                hasToken = false
            } else {
                current.append(character)
                hasToken = true
            }
        }
        if hasToken { tokens.append(current) }
        return tokens
    }
}

/// Чекає, поки процес завершиться і закриє обидва канали виводу, — тоді жоден рядок не загубиться.
/// Якщо канали тримає дочірній фоновий процес, після виходу чекаємо не довше 1 с.
@MainActor
final class ProcessCompletion {
    private var continuation: CheckedContinuation<Int32, Never>?
    private var status: Int32?
    private var closedStreams = 0
    private var finished = false

    func wait() async -> Int32 {
        if finished, let status { return status }
        return await withCheckedContinuation { continuation in
            self.continuation = continuation
            finishIfReady()
        }
    }

    func streamClosed() {
        closedStreams += 1
        finishIfReady()
    }

    func exited(_ status: Int32) {
        self.status = status
        finishIfReady()
        Task { [weak self] in
            try? await Task.sleep(for: .seconds(1))
            self?.finish()
        }
    }

    private func finishIfReady() {
        if status != nil && closedStreams >= 2 { finish() }
    }

    private func finish() {
        guard let status else { return }
        finished = true
        guard let continuation else { return }
        self.continuation = nil
        continuation.resume(returning: status)
    }
}
