import XCTest
@testable import PoshTerm

/// Повний цикл даних на справжньому pwsh і БД у пам'яті:
/// команда → pwsh → вивід у блоці → запис у history_entry → вибірка з БД.
final class TerminalSessionTests: XCTestCase {
    @MainActor
    func testCommandOutputIsShownAndSavedToHistory() async throws {
        guard let pwsh = PwshProcess.locate() else { throw XCTSkip("pwsh не встановлено") }
        let history = SQLiteHistoryRepository(try AppDatabase.inMemory())
        let session = InteractiveSession(history: history, backend: LocalPwshBackend(pwshURL: pwsh))
        let dispatcher = CommandDispatcher(session: session, assistant: StubAssistant())
        defer { session.shutdown() }
        try await waitUntilIdle(session)

        await dispatcher.run("Write-Output ('PoshTerm ' + (6 * 7))")

        let block = try XCTUnwrap(session.blocks.last)
        XCTAssertEqual(block.exitCode, 0)
        XCTAssertEqual(block.kind, .powershell, "у режимі «Авто» звичайна команда йде в PowerShell")
        XCTAssertTrue(block.lines.contains { $0.text == "PoshTerm 42" }, "вивід: \(block.lines)")

        let saved = try XCTUnwrap(history.recent(limit: 1).first)
        XCTAssertEqual(saved.command, "Write-Output ('PoshTerm ' + (6 * 7))")
        XCTAssertEqual(saved.exitCode, 0)
        XCTAssertNotNil(saved.durationMs)
    }

    @MainActor
    func testWorkingDirectoryIsKeptAndErrorsGetNonZeroExitCode() async throws {
        guard let pwsh = PwshProcess.locate() else { throw XCTSkip("pwsh не встановлено") }
        let history = SQLiteHistoryRepository(try AppDatabase.inMemory())
        let session = InteractiveSession(history: history, backend: LocalPwshBackend(pwshURL: pwsh))
        let dispatcher = CommandDispatcher(session: session, assistant: StubAssistant())
        defer { session.shutdown() }
        try await waitUntilIdle(session)

        await dispatcher.run("Set-Location /tmp")
        XCTAssertTrue(session.workingDirectory.hasSuffix("tmp"), session.workingDirectory)

        await dispatcher.run("Get-Item ./poshterm-no-such-file")
        XCTAssertEqual(session.blocks.last?.exitCode, 1)
        XCTAssertEqual(try history.recent(limit: 1).first?.exitCode, 1)
    }

    @MainActor
    private func waitUntilIdle(_ session: TerminalSession, timeout: TimeInterval = 20) async throws {
        let deadline = Date().addingTimeInterval(timeout)
        while session.state != .idle {
            if case .failed(let message) = session.state {
                XCTFail(message)
                return
            }
            if Date() > deadline {
                XCTFail("pwsh не відповів за \(Int(timeout)) с")
                return
            }
            try await Task.sleep(for: .milliseconds(50))
        }
    }
}
