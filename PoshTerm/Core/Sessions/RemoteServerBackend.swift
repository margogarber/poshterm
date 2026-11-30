import Foundation
import PoshTermShared

/// Конкретна реалізація мосту для ЛР9: команди виконуються не в процесі цього застосунку,
/// а на сервері `poshterm-server`, з яким клієнт говорить по TCP (`ServerConnection`).
///
/// Панель, вкладки, split, історія і підсвічування про це не знають — для абстракції
/// `TerminalSession` це ще один `SessionBackend` (так ЛР7 готувала ЛР9).
///
/// Відмінність від локальних бекендів: сесія належить серверу. Якщо закрити вкладку посеред
/// довгої команди, сервер її не зупиняє — до сесії можна під'єднатися знову (`:attach`)
/// і побачити вивід, що накопичився. Сесія без команди при закритті вкладки завершується.
@MainActor
final class RemoteServerBackend: SessionBackend {
    enum Mode: Equatable {
        /// Нова сесія на сервері з цією оболонкою.
        case open(RemoteShell)
        /// Під'єднатися до наявної сесії (початок ідентифікатора; `nil` — остання від'єднана).
        case attach(String?)
    }

    private(set) var kind: BackendKind
    var onEvent: (@MainActor (BackendEvent) -> Void)?

    let host: String
    let port: UInt16
    private var mode: Mode
    private var connection: ServerConnection?
    /// Сесія на сервері, з якою працює ця панель.
    private(set) var remote: RemoteSessionInfo?
    private var pendingCommand: UUID?
    private var continuation: CheckedContinuation<CommandOutcome, Never>?
    /// Сервер виконує команду, запущену не нами (після :attach до зайнятої сесії).
    private var remoteBusy = false
    private var startedAt = Date()

    /// Нова сесія: `.remote` — PowerShell, `.remoteZsh` — zsh.
    init(kind: BackendKind = .remote,
         host: String = ServerConnection.configuredHost,
         port: UInt16 = ServerConnection.configuredPort) {
        self.kind = kind
        self.host = host
        self.port = port
        mode = .open(kind == .remoteZsh ? .zsh : .pwsh)
    }

    /// Під'єднання до сесії, що вже є на сервері.
    init(attaching selector: String?, shell: RemoteShell? = nil,
         host: String = ServerConnection.configuredHost,
         port: UInt16 = ServerConnection.configuredPort) {
        kind = shell == .zsh ? .remoteZsh : .remote
        self.host = host
        self.port = port
        mode = .attach(selector)
    }

    var dialect: ShellDialect { kind.dialect }

    var detail: String {
        var text = L("сервер %@:%ld", host, Int(port))
        if let remote { text += " · " + L("сесія %@", remote.shortID) }
        return text
    }

    /// Сервер працює на цьому ж Mac (127.0.0.1), тож «~» — та сама домашня папка.
    var homeDirectory: String { FileManager.default.homeDirectoryForCurrentUser.path }

    var isReady: Bool { remote != nil && continuation == nil && !remoteBusy }

    /// Повідомлення про зайнятість для рядка вводу.
    var busyMessage: String? {
        remoteBusy ? L("Сесія на сервері ще виконує команду, запущену раніше. Зачекайте або ⌃C.") : nil
    }

    // MARK: - SessionBackend

    func start(in directory: String) throws {
        connection?.close()
        remote = nil
        remoteBusy = false
        startedAt = Date()
        let connection = ServerConnection(host: host, port: port)
        self.connection = connection
        connection.onReady = { [weak self, weak connection] in
            guard let self, let connection else { return }
            switch self.mode {
            case .open(let shell): connection.send(.openSession(shell: shell, directory: directory))
            case .attach(let selector): connection.send(.attachSession(selector: selector))
            }
        }
        connection.onMessage = { [weak self] message in self?.receive(message) }
        connection.onClose = { [weak self] reason in self?.connectionClosed(reason: reason) }
        connection.open()
    }

    func run(_ command: String) async -> CommandOutcome {
        guard let remote, let connection, continuation == nil, !remoteBusy else {
            onEvent?(.output(busyMessage ?? L("Немає з'єднання з сервером"), isError: true))
            return CommandOutcome(exitCode: 127)
        }
        let id = UUID()
        pendingCommand = id
        return await withCheckedContinuation { continuation in
            self.continuation = continuation
            connection.send(.runCommand(sessionID: remote.id, commandID: id, text: command))
        }
    }

    func interrupt() {
        guard let remote, continuation != nil || remoteBusy else { return }
        connection?.send(.interrupt(sessionID: remote.id))
    }

    /// Закриття панелі або заміна бекенду. Якщо команда ще виконується — лише від'єднуємось:
    /// сесія на сервері працює далі, і до неї можна повернутися (:attach). Інакше — завершуємо її.
    func stop() {
        if let remote, continuation == nil, !remoteBusy {
            connection?.send(.closeSession(sessionID: remote.id))
        }
        let connection = connection
        self.connection = nil
        // Кадр closeSession має встигнути піти до закриття з'єднання.
        Task { @MainActor in
            try? await Task.sleep(for: .milliseconds(200))
            connection?.close()
        }
        resume(CommandOutcome(exitCode: 130))
        remote = nil
    }

    // MARK: - Повідомлення сервера

    private func receive(_ message: ServerMessage) {
        switch message {
        case .welcome:
            break

        case .sessionOpened(let info):
            remote = info
            mode = .open(info.shell)       // перезапуск після збою — вже нова сесія
            onEvent?(.output(L("Сервер %@ · сесія %@ · %@", "\(host):\(port)", info.shortID, info.shell.title), isError: false))
            onEvent?(.ready(directory: info.directory))

        case .sessionAttached(let info, let backlog):
            remote = info
            kind = info.shell == .zsh ? .remoteZsh : .remote
            mode = .open(info.shell)
            remoteBusy = info.isBusy
            onEvent?(.output(L("Під'єднано до сесії %@ (%@) на сервері %@", info.shortID, info.shell.title, "\(host):\(port)"),
                             isError: false))
            if !backlog.isEmpty {
                onEvent?(.output(L("── останній вивід сесії (%ld рядків) ──", backlog.count), isError: false))
                for chunk in backlog { onEvent?(.output(chunk.text, isError: chunk.isError)) }
                onEvent?(.output("──", isError: false))
            }
            if info.isBusy, let command = info.lastCommand {
                onEvent?(.output(L("Команда «%@» ще виконується — її вивід з'явиться тут.", command), isError: false))
            }
            onEvent?(.ready(directory: info.directory))

        case .output(let sessionID, let chunk):
            guard sessionID == remote?.id else { return }
            onEvent?(.output(chunk.text, isError: chunk.isError))

        case .commandFinished(let sessionID, let commandID, let exitCode, let directory):
            guard sessionID == remote?.id else { return }
            remote?.directory = directory
            if commandID == pendingCommand {
                resume(CommandOutcome(exitCode: exitCode, directory: directory))
            } else if remoteBusy {
                remoteBusy = false
                onEvent?(.output(L("Команда на сервері завершилась з кодом %ld.", exitCode), isError: exitCode != 0))
            }

        case .sessionClosed(let sessionID, let reason):
            guard sessionID == remote?.id else { return }
            remote = nil
            resume(CommandOutcome(exitCode: 1))
            onEvent?(.unavailable(L("Сесію на сервері закрито: %@", reason)))

        case .sessions:
            break

        case .failure(let text):
            if remote == nil {
                connection?.close()
                connection = nil
                onEvent?(.unavailable(L("Сервер: %@", text)))
            } else if continuation != nil {
                onEvent?(.output(text, isError: true))
                resume(CommandOutcome(exitCode: 1))
            } else {
                onEvent?(.output(text, isError: true))
            }
        }
    }

    private func connectionClosed(reason: String?) {
        let wasConnected = remote != nil
        connection = nil
        remote = nil
        remoteBusy = false
        resume(CommandOutcome(exitCode: 1))
        let why = reason ?? L("з'єднання закрито")
        if wasConnected {
            onEvent?(.unavailable(L("З'єднання з сервером %@ втрачено: %@", "\(host):\(port)", why)))
        } else {
            onEvent?(.unavailable(L("Не вдалося під'єднатися до сервера %@: %@. Запустіть сервер: %@",
                                    "\(host):\(port)", why, Self.startHint)))
        }
    }

    private func resume(_ outcome: CommandOutcome) {
        pendingCommand = nil
        let pending = continuation
        continuation = nil
        pending?.resume(returning: outcome)
    }

    /// Як запустити сервер (для повідомлень і налаштувань).
    static let startHint = "cd ~/Xcode/PoshTerm/poshterm-server && swift run poshterm-server"
}
