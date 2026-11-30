import XCTest
@testable import PoshTerm

/// ЛР9 — клієнт-сервер: клієнтська частина застосунку (бекенд мосту `RemoteServerBackend`).
/// Сам сервер і спільна частина перевіряються своїми тестами (`swift test` у poshterm-server і PoshTermShared).
final class ClientServerTests: XCTestCase {
    @MainActor
    private func waitForState(_ session: TerminalSession, timeout: TimeInterval = 15,
                              _ done: (SessionState) -> Bool) async throws {
        let deadline = Date().addingTimeInterval(timeout)
        while !done(session.state) {
            if Date() > deadline { return XCTFail("стан \(session.state) за \(Int(timeout)) с") }
            try await Task.sleep(for: .milliseconds(30))
        }
    }

    /// Порт, на якому точно ніхто не слухає.
    private func freePort() -> UInt16 { UInt16.random(in: 50_000...59_999) }

    func testShellPickerAndLocationMenuMapping() {
        // PowerShell ↔ zsh угорі вікна: на цьому Mac і на сервері.
        XCTAssertEqual(BackendKind.local.switching(to: .zsh), .zsh)
        XCTAssertEqual(BackendKind.zsh.switching(to: .powershell), .local)
        XCTAssertEqual(BackendKind.zsh.switching(to: .powershell, powerShellFallback: .demo), .demo)
        XCTAssertEqual(BackendKind.remote.switching(to: .zsh), .remoteZsh)
        XCTAssertEqual(BackendKind.remoteZsh.switching(to: .powershell), .remote)
        XCTAssertEqual(BackendKind.sandbox.switching(to: .powershell), .sandbox, "та сама мова — без змін")
        // «Цей Mac» ↔ «Сервер» зберігає оболонку.
        XCTAssertEqual(BackendKind.zsh.moving(toServer: true), .remoteZsh)
        XCTAssertEqual(BackendKind.local.moving(toServer: true), .remote)
        XCTAssertEqual(BackendKind.remoteZsh.moving(toServer: false), .zsh)
        XCTAssertEqual(BackendKind.remote.moving(toServer: false), .local)
        XCTAssertEqual(BackendKind.remoteZsh.dialect, .zsh)
        XCTAssertTrue(BackendKind.remote.isRemote)
        XCTAssertFalse(BackendKind.zsh.isRemote)
    }

    func testDirectivesForServer() throws {
        XCTAssertEqual((try DirectiveParser.parse(":shell server") as? ShellDirective)?.backend, .remote)
        XCTAssertEqual((try DirectiveParser.parse(":shell server-zsh") as? ShellDirective)?.backend, .remoteZsh)
        XCTAssertEqual((try DirectiveParser.parse(":attach 3F2A") as? AttachDirective)?.selector, "3f2a")
        XCTAssertNil((try DirectiveParser.parse(":attach") as? AttachDirective)?.selector)
        XCTAssertThrowsError(try DirectiveParser.parse(":attach a b"))
    }

    /// Сервер не запущено: сесія показує зрозумілу помилку і не перезапускає бекенд у циклі.
    @MainActor
    func testUnreachableServerGivesClearErrorWithoutRestartLoop() async throws {
        let history = SQLiteHistoryRepository(try AppDatabase.inMemory())
        let backend = RemoteServerBackend(kind: .remote, host: "127.0.0.1", port: freePort())
        let session = InteractiveSession(history: history, directory: NSTemporaryDirectory(), backend: backend)
        defer { session.shutdown() }
        try await waitForState(session) { if case .failed = $0 { return true }; return false }

        let errors = session.blocks.flatMap(\.lines).filter(\.isError).map(\.text)
        XCTAssertEqual(errors.count, 1, "\(errors)")
        XCTAssertTrue(errors[0].contains("poshterm-server"), "підказка, як запустити сервер: \(errors[0])")
        XCTAssertFalse(session.blocks.contains { $0.lines.contains { $0.text.contains("перезапущено") } })

        // Наступна команда пробує під'єднатися знову і завершується помилкою, а не зависає.
        let dispatcher = CommandDispatcher(session: session, assistant: StubAssistant())
        dispatcher.mode = .powershell
        await dispatcher.run("Get-Date")
        XCTAssertNotEqual(session.blocks.last?.exitCode, 0)
        XCTAssertEqual(try history.recent(limit: 1).first?.command, "Get-Date")
    }

    /// Повний шлях через справжній сервер, якщо він запущений (скрипт ЛР9 запускає його перед тестами).
    @MainActor
    func testRunsCommandsOnRunningServer() async throws {
        let probe = RemoteServerBackend(kind: .remoteZsh, host: "127.0.0.1", port: 7878)
        let history = SQLiteHistoryRepository(try AppDatabase.inMemory())
        let session = InteractiveSession(history: history, directory: NSTemporaryDirectory(), backend: probe)
        defer { session.shutdown() }
        try await waitForState(session) { $0 == .idle || { if case .failed = $0 { return true }; return false }($0) }
        try XCTSkipIf(session.state != .idle, "poshterm-server не запущено на 127.0.0.1:7878")

        let dispatcher = CommandDispatcher(session: session, assistant: StubAssistant())
        await dispatcher.run("cd /usr && echo \"привіт із сервера\"")
        let block = try XCTUnwrap(session.blocks.last)
        XCTAssertEqual(block.exitCode, 0)
        XCTAssertTrue(block.lines.contains { $0.text == "привіт із сервера" }, "\(block.lines)")
        XCTAssertEqual(session.workingDirectory, "/usr", "папка сесії на сервері зберігається")
        XCTAssertEqual(session.dialect, .zsh)
        XCTAssertTrue(session.backendDetail.contains("127.0.0.1:7878"))

        await dispatcher.run("false")
        XCTAssertEqual(session.blocks.last?.exitCode, 1)
    }
}
