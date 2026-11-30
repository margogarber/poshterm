import Foundation

/// Конкретна реалізація 3: демо-бекенд без PowerShell.
///
/// Імітує кілька команд над невеликою вигаданою файловою системою в пам'яті.
/// Потрібен, щоб показати термінал на комп'ютері без pwsh (захист, презентація),
/// і для unit-тестів сесій: відповідає миттєво і завжди однаково.
/// Те, що сесія працює з ним так само, як зі справжнім pwsh, — головна перевірка мосту.
@MainActor
final class DemoBackend: SessionBackend {
    var kind: BackendKind { .demo }
    var detail: String { L("демо-режим, команди не виконуються в PowerShell") }
    let homeDirectory = "/Users/demo"
    var onEvent: (@MainActor (BackendEvent) -> Void)?

    /// Вигадані папки і файли: шлях → вміст (папка — `nil`).
    private(set) var files: [String: String?] = [
        "/Users/demo": nil,
        "/Users/demo/Documents": nil,
        "/Users/demo/Documents/lab7.docx": "звіт",
        "/Users/demo/Documents/notes.txt": "Bridge відокремлює абстракцію від реалізації",
        "/Users/demo/Downloads": nil,
        "/Users/demo/Downloads/pwsh.pkg": "",
    ]
    private(set) var directory = "/Users/demo"
    private var isRunning = false
    private var isStarted = false
    private var sleepTask: Task<Void, Error>?
    private var generation = 0

    /// Затримка «запуску» — щоб у UI було видно стан «запуск…» як у справжнього pwsh.
    let startupDelay: Duration

    init(startupDelay: Duration = .zero) {
        self.startupDelay = startupDelay
    }

    var isReady: Bool { isStarted && !isRunning }

    /// Команди, які «розуміє» демо (для довідки і помилки).
    static let supported = ["Get-Location", "Set-Location", "Get-ChildItem", "Get-Content",
                            "Write-Output", "Get-Date", "Start-Sleep", "exit"]

    func start(in directory: String) throws {
        // Справжньої папки в демо немає — стартуємо в домашній демо-папці.
        isStarted = false
        generation += 1
        let current = generation
        let delay = startupDelay
        Task { [weak self] in
            if delay > .zero { try? await Task.sleep(for: delay) }
            guard let self, self.generation == current else { return }
            self.isStarted = true
            self.emit("PowerShell (демо) · команди: \(Self.supported.joined(separator: ", "))")
            self.onEvent?(.ready(directory: self.directory))
        }
    }

    func run(_ command: String) async -> CommandOutcome {
        guard isStarted, !isRunning else {
            emit("Демо-бекенд ще запускається", isError: true)
            return CommandOutcome(exitCode: 127)
        }
        isRunning = true
        defer { isRunning = false }
        let code = await execute(command.trimmingCharacters(in: .whitespaces))
        return CommandOutcome(exitCode: code, directory: directory)
    }

    func interrupt() {
        sleepTask?.cancel()
    }

    func stop() {
        generation += 1
        sleepTask?.cancel()
        isStarted = false
    }

    // MARK: - Імітація команд

    private func execute(_ line: String) async -> Int {
        let words = line.split(separator: " ", omittingEmptySubsequences: true).map(String.init)
        guard let name = words.first?.lowercased() else { return 0 }
        let argument = words.dropFirst().first { !$0.hasPrefix("-") }.map(Self.unquote)

        switch name {
        case "get-location", "pwd", "gl":
            emit("")
            emit("Path")
            emit("----")
            emit(directory)
            return 0
        case "set-location", "cd", "sl":
            let target = resolve(argument ?? "~")
            guard files.keys.contains(target), files[target]! == nil else {
                emit("Set-Location: Cannot find path '\(argument ?? "")' because it does not exist.", isError: true)
                return 1
            }
            directory = target
            return 0
        case "get-childitem", "ls", "dir", "gci":
            let folder = resolve(argument ?? ".")
            let children = files.keys
                .filter { ($0 as NSString).deletingLastPathComponent == folder && $0 != folder }
                .sorted()
            emit("")
            emit("    Directory: \(folder)")
            emit("")
            emit("Mode    Name")
            emit("----    ----")
            for path in children {
                emit("\(files[path]! == nil ? "d----" : "-a---")   \((path as NSString).lastPathComponent)")
            }
            return 0
        case "get-content", "cat", "gc":
            let path = resolve(argument ?? "")
            guard let entry = files[path], let text = entry else {
                emit("Get-Content: Cannot find path '\(argument ?? "")' because it does not exist.", isError: true)
                return 1
            }
            text.split(separator: "\n", omittingEmptySubsequences: false).forEach { emit(String($0)) }
            return 0
        case "write-output", "echo":
            emit(words.dropFirst().map(Self.unquote).joined(separator: " "))
            return 0
        case "get-date":
            emit(Date().formatted(date: .complete, time: .standard))
            return 0
        case "start-sleep", "sleep":
            let seconds = Double(argument ?? "1") ?? 1
            let task = Task { try await Task.sleep(for: .seconds(seconds)) }
            sleepTask = task
            do {
                try await task.value
                return 0
            } catch {
                emit("Команду перервано (⌃C).", isError: true)
                return 130
            }
        case "exit":
            return Int(argument ?? "0") ?? 0
        default:
            emit("\(words[0]): демо-бекенд не виконує цю команду. Доступні: \(Self.supported.joined(separator: ", ")). "
                 + "Справжній PowerShell — меню бекенду → «Локальний pwsh».", isError: true)
            return 1
        }
    }

    private func emit(_ line: String, isError: Bool = false) {
        onEvent?(.output(line, isError: isError))
    }

    /// Абсолютний шлях у демо-файловій системі: `~`, `..`, `.` і відносні шляхи.
    func resolve(_ path: String) -> String {
        var parts: [String]
        if path.hasPrefix("/") {
            parts = []
        } else if path == "~" || path.hasPrefix("~/") {
            parts = homeDirectory.split(separator: "/").map(String.init)
        } else {
            parts = directory.split(separator: "/").map(String.init)
        }
        let rest = path.hasPrefix("~") ? String(path.dropFirst()) : path
        for part in rest.split(separator: "/") {
            switch part {
            case ".": continue
            case "..": if !parts.isEmpty { parts.removeLast() }
            default: parts.append(String(part))
            }
        }
        return "/" + parts.joined(separator: "/")
    }

    private static func unquote(_ text: String) -> String {
        text.trimmingCharacters(in: CharacterSet(charactersIn: "\"'"))
    }
}
