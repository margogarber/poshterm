import Foundation

/// Потік, з якого прийшов рядок виводу pwsh.
enum OutputStreamKind: Sendable {
    case stdout
    case stderr
}

/// Дочірній процес PowerShell 7 (pwsh), з яким застосунок спілкується через три канали (Pipe).
/// Той самий клас запускає й довільні виконувані файли (`ExecutableStrategy`, лаба 4) —
/// для цього передаються інший шлях і аргументи.
///
/// Один процес живе стільки ж, скільки вікно терміналу, тому `cd` і змінні зберігаються
/// між командами. Байти з каналів збираються в повні рядки, тому символ UTF-8 ніколи
/// не розривається посередині. Колбеки викликаються на фонових чергах `FileHandle`.
final class PwshProcess: @unchecked Sendable {
    /// Типові місця встановлення pwsh на macOS: Homebrew (Apple Silicon / Intel) і pkg від Microsoft.
    static let searchPaths = [
        "/opt/homebrew/bin/pwsh",
        "/usr/local/bin/pwsh",
        "/usr/local/microsoft/powershell/7/pwsh",
    ]

    /// Шлях до pwsh не зашитий у код: беремо перший виконуваний файл зі списку.
    static func locate() -> URL? {
        searchPaths
            .first { FileManager.default.isExecutableFile(atPath: $0) }
            .map { URL(fileURLWithPath: $0) }
    }

    /// Аргументи постійної сесії: команди читаються зі stdin.
    static let sessionArguments = ["-NoLogo", "-NoProfile", "-NonInteractive", "-Command", "-"]

    let executableURL: URL
    let arguments: [String]
    /// Додаткові змінні оточення (бекенд-пісочниця ЛР7 підміняє HOME).
    var environmentOverrides: [String: String] = [:]
    /// Повний рядок виводу (без символу нового рядка).
    var onLine: (@Sendable (String, OutputStreamKind) -> Void)?
    /// Канал виводу закрито (EOF), усі його рядки вже передано в `onLine`.
    var onClose: (@Sendable (OutputStreamKind) -> Void)?
    /// Процес завершився (код виходу).
    var onExit: (@Sendable (Int32) -> Void)?

    private let process = Process()
    private let input = Pipe()
    private let output = Pipe()
    private let errors = Pipe()
    private let lock = NSLock()
    private var buffers: [OutputStreamKind: Data] = [:]

    init(executableURL: URL, arguments: [String] = PwshProcess.sessionArguments) {
        self.executableURL = executableURL
        self.arguments = arguments
    }

    deinit {
        if process.isRunning { process.terminate() }
    }

    var isRunning: Bool { process.isRunning }

    /// PID процесу — для ⌃C у zsh (сигнал його дочірнім процесам, ЛР8).
    var processIdentifier: Int32 { process.processIdentifier }

    /// Запускає процес; для сесії це `pwsh -NoLogo -NoProfile -NonInteractive -Command -` (команди зі stdin).
    func start(in directory: URL) throws {
        process.executableURL = executableURL
        process.arguments = arguments

        var environment = ProcessInfo.processInfo.environment
        environment["TERM"] = "dumb"        // без ANSI-послідовностей курсора
        environment["NO_COLOR"] = "1"       // без кольорових escape-кодів у виводі
        // Застосунки з Finder отримують короткий PATH — додаємо Homebrew, щоб працювали git, brew тощо.
        let path = environment["PATH"] ?? "/usr/bin:/bin:/usr/sbin:/sbin"
        environment["PATH"] = "/opt/homebrew/bin:/usr/local/bin:" + path
        environment.merge(environmentOverrides) { $1 }
        process.environment = environment
        process.currentDirectoryURL = directory

        process.standardInput = input
        process.standardOutput = output
        process.standardError = errors

        output.fileHandleForReading.readabilityHandler = { [weak self] handle in
            self?.receive(handle.availableData, from: .stdout, handle: handle)
        }
        errors.fileHandleForReading.readabilityHandler = { [weak self] handle in
            self?.receive(handle.availableData, from: .stderr, handle: handle)
        }
        process.terminationHandler = { [weak self] finished in
            self?.onExit?(finished.terminationStatus)
        }
        try process.run()
    }

    /// Пише текст у stdin процесу. Помилку запису в закритий канал ігноруємо:
    /// про завершення процесу повідомить `onExit`.
    func send(_ text: String) {
        try? input.fileHandleForWriting.write(contentsOf: Data(text.utf8))
    }

    /// Закриває stdin: програма, що читає ввід, отримає кінець файлу замість очікування.
    func closeInput() {
        try? input.fileHandleForWriting.close()
    }

    /// ⌃C — сигнал SIGINT.
    func interrupt() {
        if process.isRunning { process.interrupt() }
    }

    func terminate() {
        if process.isRunning { process.terminate() }
    }

    // MARK: - Збирання рядків

    private func receive(_ data: Data, from stream: OutputStreamKind, handle: FileHandle) {
        if data.isEmpty {                       // EOF: процес закрив канал
            handle.readabilityHandler = nil
            flush(stream)
            onClose?(stream)
            return
        }
        var lines: [String] = []
        lock.lock()
        var buffer = buffers[stream, default: Data()]
        buffer.append(data)
        while let newline = buffer.firstIndex(of: 0x0A) {
            lines.append(Self.decode(buffer[buffer.startIndex..<newline]))
            buffer.removeSubrange(buffer.startIndex...newline)
        }
        buffers[stream] = buffer
        let callback = onLine
        lock.unlock()
        for line in lines { callback?(line, stream) }
    }

    private func flush(_ stream: OutputStreamKind) {
        lock.lock()
        let rest = buffers[stream] ?? Data()
        buffers[stream] = nil
        let callback = onLine
        lock.unlock()
        if !rest.isEmpty { callback?(Self.decode(rest), stream) }
    }

    private static func decode(_ data: Data) -> String {
        var line = String(decoding: data, as: UTF8.self)
        if line.hasSuffix("\r") { line.removeLast() }
        return line
    }
}
