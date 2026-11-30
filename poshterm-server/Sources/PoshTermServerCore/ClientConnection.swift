import Foundation
import Network
import PoshTermShared

/// Одне TCP-з'єднання з клієнтом (вкладкою PoshTerm).
/// Збирає байти в кадри, розбирає `ClientMessage` і передає їх `SessionManager`;
/// відповіді й вивід сесій надсилає назад кадрами `ServerMessage`.
public final class ClientConnection {
    public let number: Int
    private let connection: NWConnection
    private let queue: DispatchQueue
    private var decoder = FrameDecoder()
    private var isClosed = false
    /// Обробник повідомлень клієнта.
    var onMessage: ((ClientConnection, ClientMessage) -> Void)?
    /// З'єднання закрито (клієнт пішов або помилка).
    var onClose: ((ClientConnection) -> Void)?
    /// Як клієнт назвав себе в `hello`.
    public internal(set) var clientName = "?"

    init(number: Int, connection: NWConnection, queue: DispatchQueue) {
        self.number = number
        self.connection = connection
        self.queue = queue
    }

    public var endpoint: String { "\(connection.endpoint)" }

    func start() {
        connection.stateUpdateHandler = { [weak self] state in
            switch state {
            case .failed, .cancelled: self?.close()
            default: break
            }
        }
        connection.start(queue: queue)
        receive()
    }

    private func receive() {
        connection.receive(minimumIncompleteLength: 1, maximumLength: 64 * 1024) { [weak self] data, _, isComplete, error in
            guard let self, !self.isClosed else { return }
            if let data, !data.isEmpty {
                do {
                    for frame in try self.decoder.append(data) {
                        let message = try MessageCodec.decode(ClientMessage.self, from: frame)
                        self.onMessage?(self, message)
                    }
                } catch {
                    self.send(.failure(message: "Bad frame: \(error)"))
                    self.close()
                    return
                }
            }
            if isComplete || error != nil {
                self.close()
            } else {
                self.receive()
            }
        }
    }

    public func send(_ message: ServerMessage) {
        guard !isClosed, let data = try? MessageCodec.frame(message) else { return }
        connection.send(content: data, completion: .contentProcessed { _ in })
    }

    public func close() {
        guard !isClosed else { return }
        isClosed = true
        connection.cancel()
        onClose?(self)
    }
}
