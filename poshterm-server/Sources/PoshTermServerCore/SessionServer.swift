import Foundation
import Network
import PoshTermShared

/// Серверна частина ЛР9: приймає TCP-з'єднання (Network.framework, аналог TcpListener з .NET)
/// і передає повідомлення клієнтів у `SessionManager`.
///
/// Усе працює на одній послідовній черзі — без блокувань і гонок між клієнтами й процесами.
public final class SessionServer {
    public let host: String
    public private(set) var port: UInt16
    public let queue = DispatchQueue(label: "poshterm-server")
    public let log: ServerLog
    public let manager: SessionManager

    private var listener: NWListener?
    private var clients: [Int: ClientConnection] = [:]
    private var nextClient = 1
    private var reaper: DispatchSourceTimer?

    public init(host: String = ServerProtocol.defaultHost, port: UInt16 = ServerProtocol.defaultPort,
                history: HistoryStore?, log: ServerLog = ServerLog(), detachedLifetime: TimeInterval = 15 * 60) {
        self.host = host
        self.port = port
        self.log = log
        manager = SessionManager(queue: queue, log: log, history: history, detachedLifetime: detachedLifetime)
    }

    public var clientCount: Int { clients.count }

    /// Запуск; `onReady` — коли сервер справді слухає порт (або помилка).
    public func start(onReady: @escaping (Result<UInt16, Error>) -> Void = { _ in }) throws {
        let parameters = NWParameters.tcp
        parameters.allowLocalEndpointReuse = true
        let requestedPort = NWEndpoint.Port(rawValue: port) ?? .any
        let listener: NWListener
        if ["127.0.0.1", "localhost", "::1"].contains(host) {
            // Лише петльовий інтерфейс: з інших комп'ютерів сервер не видно.
            parameters.requiredInterfaceType = .loopback
            listener = try NWListener(using: parameters, on: requestedPort)
        } else {
            parameters.requiredLocalEndpoint = .hostPort(host: NWEndpoint.Host(host), port: requestedPort)
            listener = try NWListener(using: parameters)
        }
        listener.newConnectionHandler = { [weak self] connection in
            self?.accept(connection)
        }
        listener.stateUpdateHandler = { [weak self] state in
            guard let self else { return }
            switch state {
            case .ready:
                self.port = listener.port?.rawValue ?? self.port
                self.log("Listening on \(self.host):\(self.port) (protocol v\(ServerProtocol.version), pid \(getpid()))")
                onReady(.success(self.port))
            case .failed(let error):
                self.log("Listener failed: \(error)")
                onReady(.failure(error))
            default:
                break
            }
        }
        self.listener = listener
        listener.start(queue: queue)

        let timer = DispatchSource.makeTimerSource(queue: queue)
        timer.schedule(deadline: .now() + 60, repeating: 60)
        timer.setEventHandler { [weak self] in self?.manager.reap() }
        timer.resume()
        reaper = timer
    }

    public func stop() {
        queue.sync {
            reaper?.cancel()
            listener?.cancel()
            for client in clients.values { client.close() }
            manager.closeAll(reason: "server stopped")
        }
    }

    private func accept(_ connection: NWConnection) {
        let client = ClientConnection(number: nextClient, connection: connection, queue: queue)
        nextClient += 1
        clients[client.number] = client
        client.onMessage = { [weak self] client, message in
            self?.manager.handle(message, from: client)
        }
        client.onClose = { [weak self] client in
            guard let self else { return }
            self.clients[client.number] = nil
            self.manager.disconnected(client)
        }
        log("client #\(client.number) connected from \(client.endpoint)")
        client.start()
    }
}
