import XCTest
@testable import PoshTerm

/// AI-помічник, що запам'ятовує запит і пропонує виправлену команду.
final class RecordingAssistant: CommandAssistant, @unchecked Sendable {
    private let lock = NSLock()
    private var tasks: [String] = []
    var lastTask: String? { lock.withLock { tasks.last } }
    var modelName: String { "recording" }

    func suggest(_ request: AssistantRequest) async throws -> CommandSuggestion {
        lock.withLock { tasks.append(request.task) }
        return CommandSuggestion(command: "Get-Item ./README.md", explanation: "Файлу немає — перевірте назву.",
                                 dangerous: false)
    }
}

/// Курсова: «Пояснити помилку» надсилає моделі команду, код і вивід, а виправлення вставляє в рядок вводу.
@MainActor
final class ExplainErrorTests: XCTestCase {
    func testExplainsLastFailedCommand() async throws {
        let assistant = RecordingAssistant()
        let session = InteractiveSession(history: SQLiteHistoryRepository(try AppDatabase.inMemory()),
                                         backend: DemoBackend())
        let pane = TerminalPane(dispatcher: CommandDispatcher(session: session, assistant: assistant))
        defer { session.shutdown() }
        let deadline = Date().addingTimeInterval(10)
        while session.state != .idle, Date() < deadline { try await Task.sleep(for: .milliseconds(20)) }

        await pane.dispatcher.run("Get-Content ./no-such-file.txt")
        let failed = try XCTUnwrap(ErrorExplanation.lastFailedBlock(in: session.blocks))

        let command = ExplainErrorCommand(pane: pane)
        XCTAssertTrue(command.isEnabled)
        command.execute()
        _ = await command.task?.value

        let task = try XCTUnwrap(assistant.lastTask)
        XCTAssertTrue(task.contains("Command: Get-Content ./no-such-file.txt"), task)
        XCTAssertTrue(task.contains("Exit code: \(failed.exitCode ?? 0)"), task)
        XCTAssertEqual(pane.dispatcher.suggestion?.command, "Get-Item ./README.md", "виправлення — у рядку вводу")
        XCTAssertNil(ErrorExplanation.lastFailedBlock(in: session.blocks), "останній блок тепер — відповідь AI")
    }
}
