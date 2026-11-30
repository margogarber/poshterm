import Foundation
import Network
import PoshTermShared

/// Клієнтська частина ЛР9: одне TCP-з'єднання з poshterm-server (Network.framework — аналог TcpClient).
///
/// Знає лише спільну частину (`ClientMessage` / `ServerMessage` і кадри `MessageCodec`) —
/// нічого про сесії, блоки виводу чи UI. Усі колбеки приходять на головний потік.
@MainActor
final class ServerConnection {
    /// Адреса сервера з налаштувань («Загальні» → «Сервер сесій»).
    static let hostKey = "serverHost"
    static let portKey = "serverPort"

    static var configuredHost: String {
        let value = UserDefaults.standard.string(forKey: hostKey)?.trimmingCharacters(in: .whitespaces) ?? ""
        return value.isEmpty ? ServerProtocol.defaultHost : value
    }

    static var configuredPort: UInt16 {
        let value = UserDefaults.standard.integer(forKey: portKey)
        return (1...65535).contains(value) ? UInt16(value) : ServerProtocol.defaultPort
    }

    let host: String
    let port: UInt16

    /// З'єднання встановлено — можна надсилати.
    var onReady: (() -> Void)?
    var onMessage: ((ServerMessage) -> Void)?
    /// З'єднання закрилось; текст — причина (nil — закрили ми самі).
    var onClose: ((String?) -> Void)?

    private var connection: NWConnection?
    private var decoder = FrameDecoder()
    private var isClosed = false
    private var isReady = false

    init(host: String = ServerConnection.configuredHost, port: UInt16 = ServerConnection.configuredPort) {
        self.host = host
        self.port = port
    }

    var address: String { "\(host):\(port)" }

    func open() {
        let connection = NWConnection(host: NWEndpoint.Host(host),
                                      port: NWEndpoint.Port(rawValue: port) ?? .any,
                                      using: .tcp)
        self.connection = connection
        connection.stateUpdateHandler = { [weak self] state in
            MainActor.assumeIsolated { self?.handle(state) }
        }
        connection.start(queue: .main)
        receive()
    }

    func send(_ message: ClientMessage) {
        guard !isClosed, let connection, let data = try? MessageCodec.frame(message) else { return }
        connection.send(content: data, completion: .contentProcessed { _ in })
    }

    /// Закрити з'єднання (без колбека `onClose`).
    func close() {
        guard !isClosed else { return }
        isClosed = true
        onClose = nil
        connection?.cancel()
    }

    // MARK: - Мережа

    private func handle(_ state: NWConnection.State) {
        switch state {
        case .ready:
            guard !isReady else { return }
            isReady = true
            send(.hello(client: "PoshTerm \(Bundle.main.infoDictionary?["CFBundleShortVersionString"] as? String ?? "")",
                        protocolVersion: ServerProtocol.version))
            onReady?()
        case .waiting(let error), .failed(let error):
            // «Connection refused» приходить як .waiting — сервер не запущено.
            finish(reason: Self.describe(error))
        case .cancelled:
            finish(reason: nil)
        default:
            break
        }
    }

    private func receive() {
        connection?.receive(minimumIncompleteLength: 1, maximumLength: 64 * 1024) { [weak self] data, _, isComplete, error in
            MainActor.assumeIsolated {
                guard let self, !self.isClosed else { return }
                if let data, !data.isEmpty {
                    do {
                        for frame in try self.decoder.append(data) {
                            self.onMessage?(try MessageCodec.decode(ServerMessage.self, from: frame))
                        }
                    } catch {
                        self.finish(reason: L("Сервер надіслав незрозумілі дані: %@", "\(error)"))
                        return
                    }
                }
                if isComplete {
                    self.finish(reason: L("Сервер закрив з'єднання"))
                } else if let error {
                    self.finish(reason: Self.describe(error))
                } else {
                    self.receive()
                }
            }
        }
    }

    private func finish(reason: String?) {
        guard !isClosed else { return }
        isClosed = true
        connection?.cancel()
        let callback = onClose
        onClose = nil
        callback?(reason)
    }

    static func describe(_ error: NWError) -> String {
        if case .posix(let code) = error, code == .ECONNREFUSED {
            return L("сервер не запущено (з'єднання відхилено)")
        }
        return error.localizedDescription
    }

    // MARK: - Разовий запит (список сесій, закриття сесії)

    /// Відкрити з'єднання, надіслати запит і дочекатися першої відповіді, що підходить.
    static func request(_ message: ClientMessage,
                        host: String = configuredHost, port: UInt16 = configuredPort,
                        timeout: Duration = .seconds(3),
                        until accept: @escaping (ServerMessage) -> Bool) async throws -> ServerMessage {
        let connection = ServerConnection(host: host, port: port)
        defer { connection.close() }
        return try await withCheckedThrowingContinuation { continuation in
            let pending = PendingReply(continuation)
            connection.onReady = { connection.send(message) }
            connection.onMessage = { reply in
                if case .failure(let text) = reply { pending.finish(.failure(BackendError(message: text))) }
                else if accept(reply) { pending.finish(.success(reply)) }
            }
            connection.onClose = { reason in
                pending.finish(.failure(BackendError(message: reason ?? L("З'єднання закрито"))))
            }
            connection.open()
            let address = connection.address
            Task { @MainActor in
                try? await Task.sleep(for: timeout)
                pending.finish(.failure(BackendError(message: L("Сервер %@ не відповідає", address))))
            }
        }
    }

    /// Список сесій сервера.
    static func sessions() async throws -> [RemoteSessionInfo] {
        let reply = try await request(.listSessions) { if case .sessions = $0 { return true }; return false }
        if case .sessions(let list) = reply { return list }
        return []
    }

    /// Завершити сесію на сервері.
    static func closeSession(_ id: UUID) async throws {
        _ = try await request(.closeSession(sessionID: id)) { message in
            if case .sessionClosed(let closed, _) = message { return closed == id }
            return false
        }
    }
}

/// Відповідь на разовий запит: перша з подій (відповідь, помилка, тайм-аут) завершує очікування.
@MainActor
private final class PendingReply {
    private var continuation: CheckedContinuation<ServerMessage, Error>?

    init(_ continuation: CheckedContinuation<ServerMessage, Error>) {
        self.continuation = continuation
    }

    func finish(_ result: Result<ServerMessage, Error>) {
        let pending = continuation
        continuation = nil
        pending?.resume(with: result)
    }
}
