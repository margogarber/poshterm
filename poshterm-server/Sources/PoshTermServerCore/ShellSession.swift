import Foundation
import PoshTermShared

/// Одна оболонка на сервері: постійний процес pwsh або zsh, у який по черзі надсилаються команди.
///
/// Протокол спілкування з процесом той самий, що в локальних бекендах застосунку (ЛР3, ЛР8):
/// після кожної команди оболонка друкує унікальний маркер з ознакою успіху, кодом виходу
/// і поточною папкою — так сервер знає, що команда завершилась.
/// Усі методи і колбеки працюють на одній послідовній черзі сервера.
public final class ShellSession {
    public let id = UUID()
    public let shell: RemoteShell
    public let startedAt = Date()
    public private(set) var directory: String
    public private(set) var isReady = false
    /// Команда, що зараз виконується (і хто її запустив).
    public private(set) var currentCommandID: UUID?
    public private(set) var lastCommand: String?
    public private(set) var commandCount = 0

    /// Рядок виводу.
    var onOutput: ((OutputChunk) -> Void)?
    /// Оболонка запустилась і чекає на команди.
    var onReady: (() -> Void)?
    /// Команда завершилась: ідентифікатор, код виходу, папка.
    var onFinished: ((UUID, Int, String) -> Void)?
    /// Процес оболонки завершився.
    var onExit: ((Int32) -> Void)?

    static let markerPrefix = "__POSHTERM_DONE_"

    private let queue: DispatchQueue
    private let process = Process()
    private let input = Pipe()
    private let output = Pipe()
    private let errors = Pipe()
    private var buffers: [Bool: Data] = [:]
    private var pendingMarker: String?
    private var interrupted = false

    public init(shell: RemoteShell, directory: String, queue: DispatchQueue) {
        self.shell = shell
        self.directory = directory
        self.queue = queue
    }

    public var isBusy: Bool { currentCommandID != nil || !isReady }

    // MARK: - Запуск

    public static let pwshPaths = ["/opt/homebrew/bin/pwsh", "/usr/local/bin/pwsh",
                                   "/usr/local/microsoft/powershell/7/pwsh"]

    public static func executable(for shell: RemoteShell) -> String? {
        switch shell {
        case .pwsh: return pwshPaths.first { FileManager.default.isExecutableFile(atPath: $0) }
        case .zsh: return FileManager.default.isExecutableFile(atPath: "/bin/zsh") ? "/bin/zsh" : nil
        }
    }

    public func start() throws {
        guard let path = Self.executable(for: shell) else {
            throw ServerError("\(shell.title) not found on the server" +
                              (shell == .pwsh ? " (brew install --cask powershell)" : ""))
        }
        var isFolder: ObjCBool = false
        if !FileManager.default.fileExists(atPath: directory, isDirectory: &isFolder) || !isFolder.boolValue {
            directory = FileManager.default.homeDirectoryForCurrentUser.path
        }
        process.executableURL = URL(fileURLWithPath: path)
        process.arguments = shell == .pwsh
            ? ["-NoLogo", "-NoProfile", "-NonInteractive", "-Command", "-"]
            : ["-f", "-s"]
        var environment = ProcessInfo.processInfo.environment
        environment["TERM"] = "dumb"
        environment["NO_COLOR"] = "1"
        environment["CLICOLOR"] = "0"
        if environment["LANG"] == nil { environment["LANG"] = "en_US.UTF-8" }
        environment["PATH"] = "/opt/homebrew/bin:/usr/local/bin:" + (environment["PATH"] ?? "/usr/bin:/bin:/usr/sbin:/sbin")
        process.environment = environment
        process.currentDirectoryURL = URL(fileURLWithPath: directory, isDirectory: true)
        process.standardInput = input
        process.standardOutput = output
        process.standardError = errors

        for (pipe, isError) in [(output, false), (errors, true)] {
            pipe.fileHandleForReading.readabilityHandler = { [weak self] handle in
                let data = handle.availableData
                if data.isEmpty { handle.readabilityHandler = nil }
                self?.queue.async { self?.receive(data, isError: isError) }
            }
        }
        process.terminationHandler = { [weak self] finished in
            let status = finished.terminationStatus
            self?.queue.async { self?.processExited(status) }
        }
        try process.run()

        let marker = Self.newMarker()
        pendingMarker = marker
        send(startupScript(marker: marker))
    }

    // MARK: - Команди

    /// Надіслати команду; `false` — оболонка ще зайнята попередньою.
    @discardableResult
    public func run(_ text: String, commandID: UUID) -> Bool {
        guard isReady, currentCommandID == nil, process.isRunning else { return false }
        currentCommandID = commandID
        lastCommand = text
        commandCount += 1
        interrupted = false
        let marker = Self.newMarker()
        pendingMarker = marker
        send(commandScript(text, marker: marker))
        return true
    }

    /// ⌃C: pwsh отримує SIGINT сам; у zsh — програма, яку він виконує (інакше оболонка завершилась би).
    public func interrupt() {
        guard currentCommandID != nil, process.isRunning else { return }
        interrupted = true
        switch shell {
        case .pwsh:
            process.interrupt()
        case .zsh:
            let pkill = Process()
            pkill.executableURL = URL(fileURLWithPath: "/usr/bin/pkill")
            pkill.arguments = ["-INT", "-P", String(process.processIdentifier)]
            if (try? pkill.run()) == nil { process.interrupt() }
        }
    }

    public func terminate() {
        if process.isRunning { process.terminate() }
    }

    public var processIdentifier: Int32 { process.processIdentifier }

    // MARK: - Скрипти оболонок (як у LocalPwshBackend / LocalZshBackend застосунку)

    private func startupScript(marker: String) -> String {
        switch shell {
        case .pwsh:
            return """
                if ($PSStyle) { $PSStyle.OutputRendering = 'PlainText' }
                $ProgressPreference = 'SilentlyContinue'
                "PowerShell $($PSVersionTable.PSVersion) · $([System.Runtime.InteropServices.RuntimeInformation]::OSDescription)"
                \(markerCommand(marker, status: "0"))

                """
        case .zsh:
            return "print -r -- \"zsh $ZSH_VERSION · $(uname -sr)\"\n\(markerCommand(marker, status: "0"))\n"
        }
    }

    private func commandScript(_ command: String, marker: String) -> String {
        switch shell {
        case .pwsh:
            return "$global:LASTEXITCODE = 0; \(command)\n\(markerCommand(marker, status: ""))\n"
        case .zsh:
            return "{\n\(command)\n} </dev/null\n__poshterm_status=$?\n\(markerCommand(marker, status: "$__poshterm_status"))\n"
        }
    }

    /// Рядок маркера: «<маркер> True <код> <папка>».
    private func markerCommand(_ marker: String, status: String) -> String {
        switch shell {
        case .pwsh: return "\"\(marker) $? $LASTEXITCODE $((Get-Location).Path)\""
        case .zsh: return "print -r -- \"\(marker) True \(status) $PWD\""
        }
    }

    private func send(_ text: String) {
        try? input.fileHandleForWriting.write(contentsOf: Data(text.utf8))
    }

    // MARK: - Вивід

    private func receive(_ data: Data, isError: Bool) {
        var buffer = buffers[isError, default: Data()]
        if data.isEmpty {                         // EOF
            buffers[isError] = nil
            if !buffer.isEmpty { handle(line: Self.decode(buffer), isError: isError) }
            return
        }
        buffer.append(data)
        var lines: [String] = []
        while let newline = buffer.firstIndex(of: 0x0A) {
            lines.append(Self.decode(buffer[buffer.startIndex..<newline]))
            buffer = Data(buffer[(newline + 1)...])
        }
        buffers[isError] = buffer
        for line in lines { handle(line: line, isError: isError) }
    }

    private func handle(line: String, isError: Bool) {
        if !isError, let marker = pendingMarker, line.hasPrefix(marker) {
            complete(report: String(line.dropFirst(marker.count)))
            return
        }
        guard !line.hasPrefix(Self.markerPrefix) else { return }
        onOutput?(OutputChunk(text: line, isError: isError))
    }

    private func complete(report: String) {
        let parts = report.dropFirst().split(separator: " ", maxSplits: 2, omittingEmptySubsequences: false)
        let succeeded = parts.count > 0 ? parts[0] == "True" : true
        let nativeCode = parts.count > 1 ? Int(parts[1]) ?? 0 : 0
        if parts.count > 2, !parts[2].isEmpty { directory = String(parts[2]) }
        pendingMarker = nil

        if !isReady {
            isReady = true
            onReady?()
            return
        }
        guard let commandID = currentCommandID else { return }
        currentCommandID = nil
        var exitCode = nativeCode != 0 ? nativeCode : (succeeded ? 0 : 1)
        if interrupted {
            onOutput?(OutputChunk(text: "Interrupted (^C).", isError: true))
            exitCode = 130
        }
        onFinished?(commandID, exitCode, directory)
    }

    private func processExited(_ status: Int32) {
        isReady = false
        pendingMarker = nil
        if let commandID = currentCommandID {
            currentCommandID = nil
            onFinished?(commandID, interrupted ? 130 : Int(status), directory)
        }
        onExit?(status)
    }

    static func newMarker() -> String { "\(markerPrefix)\(UUID().uuidString)__" }

    private static func decode(_ data: Data) -> String {
        var line = String(decoding: data, as: UTF8.self)
        if line.hasSuffix("\r") { line.removeLast() }
        return line
    }
}

public struct ServerError: Error, CustomStringConvertible {
    public var description: String
    public init(_ description: String) { self.description = description }
}
