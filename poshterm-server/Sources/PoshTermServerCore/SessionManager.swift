import Foundation
import PoshTermShared

/// Бізнес-логіка сервера: живі сесії оболонок і клієнти, під'єднані до них.
///
/// Головна ідея клієнт-сервера для терміналу: сесія належить серверу, а не вікну.
/// Якщо клієнт від'єднався (закрив вкладку посеред довгої команди), сесія лишається жити,
/// її вивід накопичується в буфері, і будь-який клієнт може під'єднатися знову (`attachSession`)
/// та побачити, що сталося. До однієї сесії можуть бути під'єднані кілька клієнтів одночасно.
public final class SessionManager {
    /// Сесія разом із тим, хто на неї дивиться.
    final class Managed {
        let shell: ShellSession
        var clients: [Int: ClientConnection] = [:]
        /// Клієнти, що чекають на запуск оболонки: `true` — під'єднання, `false` — відкриття.
        var waiting: [(ClientConnection, attach: Bool)] = []
        /// Останні рядки виводу — для тих, хто під'єднається пізніше.
        var backlog: [OutputChunk] = []
        /// Хто запустив поточну команду (номер клієнта) і запис в історії.
        var runningBy: Int?
        var historyID: Int64?
        var commandStartedAt = Date()
        var detachedAt: Date?

        init(shell: ShellSession) { self.shell = shell }
    }

    public static let backlogLimit = 500

    private let queue: DispatchQueue
    private let log: ServerLog
    private let history: HistoryStore?
    /// Скільки тримати від'єднану сесію без команди, перш ніж закрити.
    public var detachedLifetime: TimeInterval
    private var sessions: [UUID: Managed] = [:]
    private var order: [UUID] = []

    public init(queue: DispatchQueue, log: ServerLog, history: HistoryStore?, detachedLifetime: TimeInterval = 15 * 60) {
        self.queue = queue
        self.log = log
        self.history = history
        self.detachedLifetime = detachedLifetime
    }

    public var sessionCount: Int { sessions.count }

    // MARK: - Повідомлення клієнтів

    func handle(_ message: ClientMessage, from client: ClientConnection) {
        switch message {
        case .hello(let name, let version):
            client.clientName = name
            log("client #\(client.number) hello: \(name), protocol v\(version)")
            client.send(.welcome(server: "poshterm-server", protocolVersion: ServerProtocol.version,
                                 host: ProcessInfo.processInfo.hostName))
            if version != ServerProtocol.version {
                client.send(.failure(message: "Protocol mismatch: server v\(ServerProtocol.version), client v\(version)"))
            }

        case .openSession(let shell, let directory):
            open(shell: shell, directory: directory, for: client)

        case .attachSession(let selector):
            attach(selector: selector, for: client)

        case .runCommand(let sessionID, let commandID, let text):
            run(text, commandID: commandID, in: sessionID, for: client)

        case .interrupt(let sessionID):
            guard let managed = sessions[sessionID] else { return }
            log("[\(RemoteSessionInfo.shortID(sessionID))] ^C from client #\(client.number)")
            managed.shell.interrupt()

        case .closeSession(let sessionID):
            guard sessions[sessionID] != nil else {
                client.send(.failure(message: "No session \(RemoteSessionInfo.shortID(sessionID))"))
                return
            }
            let reason = "closed by client #\(client.number)"
            let subscribed = sessions[sessionID]?.clients[client.number] != nil
            close(sessionID, reason: reason)
            if !subscribed { client.send(.sessionClosed(sessionID: sessionID, reason: reason)) }

        case .listSessions:
            client.send(.sessions(order.compactMap { sessions[$0].map(info) }))
        }
    }

    /// Клієнт від'єднався: його сесії лишаються жити (до `detachedLifetime` без команд).
    func disconnected(_ client: ClientConnection) {
        log("client #\(client.number) disconnected")
        for (id, managed) in sessions where managed.clients[client.number] != nil {
            managed.clients[client.number] = nil
            if managed.clients.isEmpty {
                managed.detachedAt = Date()
                let state = managed.shell.currentCommandID != nil ? "command still running" : "idle"
                log("[\(RemoteSessionInfo.shortID(id))] detached (\(state)); kept for :attach")
            }
        }
        for managed in sessions.values {
            managed.waiting.removeAll { $0.0 === client }
        }
    }

    // MARK: - Сесії

    private func open(shell: RemoteShell, directory: String, for client: ClientConnection) {
        let session = ShellSession(shell: shell, directory: directory, queue: queue)
        let managed = Managed(shell: session)
        managed.waiting.append((client, attach: false))
        wire(managed)
        do {
            try session.start()
        } catch {
            log("client #\(client.number): cannot start \(shell.rawValue): \(error)")
            client.send(.failure(message: "\(error)"))
            return
        }
        sessions[session.id] = managed
        order.append(session.id)
        log("[\(RemoteSessionInfo.shortID(session.id))] opened \(shell.rawValue) (pid \(session.processIdentifier)) in \(session.directory) for client #\(client.number)")
    }

    private func attach(selector: String?, for client: ClientConnection) {
        let candidates = order.reversed().compactMap { sessions[$0] }
        let found: Managed?
        if let selector, !selector.isEmpty {
            let prefix = selector.lowercased()
            found = candidates.first { $0.shell.id.uuidString.lowercased().hasPrefix(prefix) }
        } else {
            found = candidates.first { $0.clients.isEmpty } ?? candidates.first
        }
        guard let managed = found else {
            client.send(.failure(message: selector.map { "No session \($0) on the server" } ?? "The server has no sessions"))
            return
        }
        if managed.shell.isReady {
            subscribe(client, to: managed)
            client.send(.sessionAttached(info(managed), backlog: managed.backlog))
            log("[\(managed.shell.shortID)] client #\(client.number) attached (\(managed.clients.count) client(s), \(managed.backlog.count) backlog lines)")
        } else {
            managed.waiting.append((client, attach: true))
        }
    }

    private func run(_ text: String, commandID: UUID, in sessionID: UUID, for client: ClientConnection) {
        guard let managed = sessions[sessionID] else {
            client.send(.failure(message: "No session \(RemoteSessionInfo.shortID(sessionID))"))
            return
        }
        subscribe(client, to: managed)
        let directory = managed.shell.directory
        guard managed.shell.run(text, commandID: commandID) else {
            client.send(.failure(message: "The session is busy with another command"))
            return
        }
        managed.runningBy = client.number
        managed.commandStartedAt = Date()
        managed.historyID = history?.recordStart(session: sessionID, shell: managed.shell.shell.rawValue,
                                                 client: client.number, command: text, directory: directory)
        log("[\(managed.shell.shortID)] #\(client.number) > \(text)")
    }

    public func close(_ id: UUID, reason: String) {
        guard let managed = sessions.removeValue(forKey: id) else { return }
        order.removeAll { $0 == id }
        managed.shell.onExit = nil
        managed.shell.terminate()
        for client in managed.clients.values { client.send(.sessionClosed(sessionID: id, reason: reason)) }
        log("[\(RemoteSessionInfo.shortID(id))] closed: \(reason)")
    }

    public func closeAll(reason: String) {
        for id in order { close(id, reason: reason) }
    }

    /// Прибрати від'єднані сесії, що давно нічого не виконують.
    public func reap(now: Date = Date()) {
        for id in order {
            guard let managed = sessions[id], managed.clients.isEmpty,
                  managed.shell.currentCommandID == nil,
                  let detachedAt = managed.detachedAt,
                  now.timeIntervalSince(detachedAt) >= detachedLifetime else { continue }
            close(id, reason: "detached for \(Int(detachedLifetime / 60)) min")
        }
    }

    // MARK: - Події оболонки → клієнти

    private func wire(_ managed: Managed) {
        let shell = managed.shell
        let id = shell.id
        shell.onReady = { [weak self, weak managed] in
            guard let self, let managed else { return }
            for (client, attach) in managed.waiting {
                self.subscribe(client, to: managed)
                client.send(attach ? .sessionAttached(self.info(managed), backlog: managed.backlog)
                                   : .sessionOpened(self.info(managed)))
            }
            managed.waiting.removeAll()
            self.log("[\(shell.shortID)] \(shell.shell.rawValue) ready")
        }
        shell.onOutput = { [weak managed] chunk in
            guard let managed else { return }
            managed.backlog.append(chunk)
            if managed.backlog.count > Self.backlogLimit {
                managed.backlog.removeFirst(managed.backlog.count - Self.backlogLimit)
            }
            for client in managed.clients.values { client.send(.output(sessionID: id, chunk: chunk)) }
        }
        shell.onFinished = { [weak self, weak managed] commandID, exitCode, directory in
            guard let self, let managed else { return }
            let duration = Int(Date().timeIntervalSince(managed.commandStartedAt) * 1000)
            if let historyID = managed.historyID {
                self.history?.recordFinish(id: historyID, exitCode: exitCode, durationMs: duration)
            }
            managed.historyID = nil
            managed.runningBy = nil
            if managed.clients.isEmpty { managed.detachedAt = Date() }
            for client in managed.clients.values {
                client.send(.commandFinished(sessionID: id, commandID: commandID, exitCode: exitCode, directory: directory))
            }
            let watchers = managed.clients.isEmpty ? "nobody attached, output kept" : "\(managed.clients.count) client(s)"
            self.log("[\(shell.shortID)] exit \(exitCode) in \(duration) ms → \(watchers)")
        }
        shell.onExit = { [weak self] status in
            guard let self else { return }
            for (client, _) in managed.waiting {
                client.send(.failure(message: "\(shell.shell.title) exited during startup (code \(status))"))
            }
            managed.waiting.removeAll()
            self.close(id, reason: "\(shell.shell.title) exited (code \(status))")
        }
    }

    private func subscribe(_ client: ClientConnection, to managed: Managed) {
        managed.clients[client.number] = client
        managed.detachedAt = nil
    }

    private func info(_ managed: Managed) -> RemoteSessionInfo {
        let shell = managed.shell
        return RemoteSessionInfo(id: shell.id, shell: shell.shell, directory: shell.directory,
                                 startedAt: shell.startedAt, isBusy: shell.currentCommandID != nil,
                                 clients: managed.clients.count, lastCommand: shell.lastCommand,
                                 commandCount: shell.commandCount)
    }
}

extension ShellSession {
    var shortID: String { RemoteSessionInfo.shortID(id) }
}
