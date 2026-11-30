import Foundation
import Network
import XCTest
import PoshTermServerCore
@testable import PoshTermShared

/// ЛР9: справжній сервер на випадковому порту + справжнє TCP-з'єднання клієнта.
final class SessionServerTests: XCTestCase {
    private var server: SessionServer!
    private var port: UInt16 = 0
    private var history: HistoryStore!
    private var historyPath = ""

    override func setUpWithError() throws {
        historyPath = NSTemporaryDirectory() + "poshterm-server-test-\(UUID().uuidString).sqlite"
        history = try HistoryStore(path: historyPath)
        let log = ServerLog()
        log.isEnabled = false
        server = SessionServer(host: "127.0.0.1", port: 0, history: history, log: log)
        let ready = expectation(description: "listening")
        var result: Result<UInt16, Error>?
        try server.start { result = $0; ready.fulfill() }
        wait(for: [ready], timeout: 5)
        port = try XCTUnwrap(result).get()
        XCTAssertNotEqual(port, 0)
    }

    override func tearDown() {
        server.stop()
        try? FileManager.default.removeItem(atPath: historyPath)
    }

    func testOpenSessionRunCommandsAndKeepState() throws {
        let client = try TestClient(port: port)
        client.send(.hello(client: "tests", protocolVersion: ServerProtocol.version))
        guard case .welcome(_, let version, _) = try client.next() else { return XCTFail("no welcome") }
        XCTAssertEqual(version, ServerProtocol.version)

        client.send(.openSession(shell: .zsh, directory: NSTemporaryDirectory()))
        guard case .sessionOpened(let info) = try client.next(where: { if case .sessionOpened = $0 { true } else { false } })
        else { return XCTFail() }
        XCTAssertEqual(info.shell, .zsh)

        // Стан оболонки (змінні, папка) живе між командами — це одна сесія на сервері.
        let first = UUID()
        client.send(.runCommand(sessionID: info.id, commandID: first, text: "cd /usr && GREETING=привіт"))
        let finished1 = try client.finished(first)
        XCTAssertEqual(finished1.exitCode, 0)
        XCTAssertEqual(finished1.directory, "/usr")

        let second = UUID()
        client.send(.runCommand(sessionID: info.id, commandID: second, text: "echo $GREETING; ls /nonexistent"))
        let finished2 = try client.finished(second)
        XCTAssertNotEqual(finished2.exitCode, 0)
        XCTAssertTrue(client.outputs(of: info.id).contains(OutputChunk(text: "привіт")))
        XCTAssertTrue(client.outputs(of: info.id).contains { $0.isError })

        // Кожна команда — у БД сервера.
        server.queue.sync {}
        XCTAssertEqual(history.count(), 2)
    }

    /// Головний сценарій ЛР9: клієнт закрив вкладку посеред довгої команди — сесія жива,
    /// інший клієнт під'єднується, бачить попередній вивід і результат.
    func testSessionSurvivesClientDisconnectAndCanBeAttached() throws {
        let first = try TestClient(port: port)
        first.send(.openSession(shell: .zsh, directory: NSTemporaryDirectory()))
        guard case .sessionOpened(let info) = try first.next(where: { if case .sessionOpened = $0 { true } else { false } })
        else { return XCTFail() }
        let command = UUID()
        first.send(.runCommand(sessionID: info.id, commandID: command, text: "echo started; sleep 1; echo done"))
        _ = try first.next(where: { if case .output(_, let chunk) = $0 { chunk.text == "started" } else { false } })
        first.close()

        let second = try TestClient(port: port)
        second.send(.attachSession(selector: nil))
        guard case .sessionAttached(let attached, let backlog) = try second.next(where: {
            if case .sessionAttached = $0 { true } else { false }
        }) else { return XCTFail() }
        XCTAssertEqual(attached.id, info.id)
        XCTAssertTrue(attached.isBusy)
        XCTAssertTrue(backlog.contains(OutputChunk(text: "started")))

        let finished = try second.finished(command, timeout: 5)
        XCTAssertEqual(finished.exitCode, 0)
        XCTAssertTrue(second.outputs(of: info.id).contains(OutputChunk(text: "done")))

        second.send(.listSessions)
        guard case .sessions(let list) = try second.next(where: { if case .sessions = $0 { true } else { false } })
        else { return XCTFail() }
        XCTAssertEqual(list.map(\.id), [info.id])
        XCTAssertEqual(list.first?.clients, 1)

        second.send(.closeSession(sessionID: info.id))
        _ = try second.next(where: { if case .sessionClosed = $0 { true } else { false } })
        XCTAssertEqual(server.queue.sync { server.manager.sessionCount }, 0)
    }

    func testAttachByPrefixAndErrors() throws {
        let client = try TestClient(port: port)
        client.send(.attachSession(selector: "ffffffff"))
        guard case .failure = try client.next() else { return XCTFail("expected failure") }

        client.send(.openSession(shell: .zsh, directory: "/"))
        guard case .sessionOpened(let info) = try client.next(where: { if case .sessionOpened = $0 { true } else { false } })
        else { return XCTFail() }
        let other = try TestClient(port: port)
        other.send(.attachSession(selector: String(info.shortID.prefix(4))))
        guard case .sessionAttached(let attached, _) = try other.next() else { return XCTFail() }
        XCTAssertEqual(attached.id, info.id)
        XCTAssertEqual(attached.clients, 2)   // двоє клієнтів дивляться на одну сесію
    }

    func testPowerShellSessionWhenInstalled() throws {
        try XCTSkipIf(ShellSession.executable(for: .pwsh) == nil, "pwsh is not installed")
        let client = try TestClient(port: port)
        client.send(.openSession(shell: .pwsh, directory: NSTemporaryDirectory()))
        guard case .sessionOpened(let info) = try client.next(where: { if case .sessionOpened = $0 { true } else { false } },
                                                              timeout: 20)
        else { return XCTFail() }
        let command = UUID()
        client.send(.runCommand(sessionID: info.id, commandID: command, text: "Set-Location /usr; 6 * 7"))
        let finished = try client.finished(command, timeout: 10)
        XCTAssertEqual(finished.exitCode, 0)
        XCTAssertEqual(finished.directory, "/usr")
        XCTAssertTrue(client.outputs(of: info.id).contains(OutputChunk(text: "42")))
    }
}

/// Мінімальний клієнт для тестів: та сама спільна частина (кадри + повідомлення), що в застосунку.
final class TestClient {
    private let connection: NWConnection
    private let queue = DispatchQueue(label: "test-client")
    private let lock = NSLock()
    private var decoder = FrameDecoder()
    private var received: [ServerMessage] = []
    private var consumed = 0

    init(port: UInt16) throws {
        connection = NWConnection(host: "127.0.0.1", port: NWEndpoint.Port(rawValue: port)!, using: .tcp)
        connection.start(queue: queue)
        receive()
    }

    private func receive() {
        connection.receive(minimumIncompleteLength: 1, maximumLength: 65536) { [weak self] data, _, isComplete, error in
            guard let self else { return }
            if let data, let frames = try? self.decoder.append(data) {
                let messages = frames.compactMap { try? MessageCodec.decode(ServerMessage.self, from: $0) }
                self.lock.lock(); self.received += messages; self.lock.unlock()
            }
            if !isComplete && error == nil { self.receive() }
        }
    }

    func send(_ message: ClientMessage) {
        connection.send(content: try! MessageCodec.frame(message), completion: .contentProcessed { _ in })
    }

    func close() { connection.cancel() }

    /// Наступне повідомлення, що задовольняє умову (пропущені теж лишаються в `received`).
    func next(where predicate: (ServerMessage) -> Bool = { _ in true }, timeout: TimeInterval = 5) throws -> ServerMessage {
        let deadline = Date().addingTimeInterval(timeout)
        while Date() < deadline {
            lock.lock()
            let pending = received[consumed...]
            if let index = pending.firstIndex(where: predicate) {
                consumed = index + 1
                let message = received[index]
                lock.unlock()
                return message
            }
            lock.unlock()
            Thread.sleep(forTimeInterval: 0.01)
        }
        throw ServerError("timeout waiting for a server message")
    }

    func finished(_ command: UUID, timeout: TimeInterval = 5) throws -> (exitCode: Int, directory: String) {
        let message = try next(where: {
            if case .commandFinished(_, let id, _, _) = $0 { id == command } else { false }
        }, timeout: timeout)
        guard case .commandFinished(_, _, let code, let directory) = message else { throw ServerError("?") }
        return (code, directory)
    }

    func outputs(of session: UUID) -> [OutputChunk] {
        lock.lock(); defer { lock.unlock() }
        return received.compactMap {
            if case .output(let id, let chunk) = $0, id == session { chunk } else { nil }
        }
    }
}
