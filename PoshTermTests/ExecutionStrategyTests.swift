import XCTest
@testable import PoshTerm

/// Заглушка AI-помічника: без мережі й Ollama.
struct StubAssistant: CommandAssistant {
    var suggestion = CommandSuggestion(command: "Get-ChildItem -Recurse -Filter *.pdf",
                                       explanation: "Шукає всі PDF-файли в поточній папці та підпапках.",
                                       dangerous: false)
    var error: AssistantError?
    var expectedTask: String?

    var modelName: String { "stub" }

    func suggest(_ request: AssistantRequest) async throws -> CommandSuggestion {
        if let error { throw error }
        if let expectedTask, request.task != expectedTask {
            throw AssistantError.badResponse("неочікуваний запит: \(request.task)")
        }
        return suggestion
    }
}

/// Патерн «Стратегія»: вибір стратегії контекстом і робота кожної з трьох стратегій.
final class ExecutionStrategyTests: XCTestCase {
    /// Окрема тимчасова папка для кожного тесту — вона ж поточна папка сесії.
    private let folder = FileManager.default.temporaryDirectory
        .appendingPathComponent("poshterm-lab4-\(UUID().uuidString)", isDirectory: true)

    override func tearDown() {
        try? FileManager.default.removeItem(at: folder)
        super.tearDown()
    }

    /// Сесія без pwsh: стратегії «Файл» і «AI» працюють і без PowerShell.
    @MainActor
    private func makeDispatcher(_ assistant: StubAssistant = StubAssistant())
        throws -> (CommandDispatcher, TerminalSession, SQLiteHistoryRepository) {
        try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
        let history = SQLiteHistoryRepository(try AppDatabase.inMemory())
        let session = InteractiveSession(history: history, directory: folder.path, backend: LocalPwshBackend(pwshURL: nil))
        return (CommandDispatcher(session: session, assistant: assistant), session, history)
    }

    private func makeScript(_ name: String, _ body: String, executable: Bool) throws -> URL {
        let url = folder.appendingPathComponent(name)
        try body.write(to: url, atomically: true, encoding: .utf8)
        if executable {
            try FileManager.default.setAttributes([.posixPermissions: 0o755], ofItemAtPath: url.path)
        }
        return url
    }

    @MainActor
    func testAutoModeChoosesStrategyByInput() throws {
        let (dispatcher, _, _) = try makeDispatcher()
        _ = try makeScript("tool.sh", "#!/bin/sh\necho hi\n", executable: true)

        XCTAssertEqual(dispatcher.strategy(for: "?? знайди всі pdf").kind, .ai)
        XCTAssertEqual(dispatcher.strategy(for: "./tool.sh --fast").kind, .executable)
        XCTAssertEqual(dispatcher.strategy(for: "\(folder.path)/tool.sh").kind, .executable)
        XCTAssertEqual(dispatcher.strategy(for: "Get-ChildItem -Recurse").kind, .powershell)
        XCTAssertEqual(dispatcher.strategy(for: "./no-such-file.sh").kind, .powershell)

        // Закріплений режим замінює стратегію незалежно від рядка.
        dispatcher.mode = .ai
        XCTAssertEqual(dispatcher.strategy(for: "Get-ChildItem").kind, .ai)
        dispatcher.mode = .executable
        XCTAssertEqual(dispatcher.strategy(for: "Get-ChildItem").kind, .executable)
    }

    @MainActor
    func testExecutableStrategyRunsSeparateProcess() async throws {
        let (dispatcher, session, history) = try makeDispatcher()
        _ = try makeScript("hello.sh", """
            #!/bin/sh
            echo "hello from $1"
            echo "warning" 1>&2
            exit 3
            """, executable: true)

        let result = await dispatcher.run("./hello.sh 'Poshterm lab'")

        XCTAssertEqual(result?.exitCode, 3)
        let block = try XCTUnwrap(session.blocks.last)
        XCTAssertEqual(block.kind, .executable)
        XCTAssertEqual(block.exitCode, 3)
        XCTAssertTrue(block.lines.contains { $0.text == "hello from Poshterm lab" }, "\(block.lines)")
        XCTAssertTrue(block.lines.contains { $0.text == "warning" && $0.isError })
        XCTAssertEqual(try history.recent(limit: 1).first?.exitCode, 3)
    }

    @MainActor
    func testScriptWithoutExecuteBitRunsWithInterpreter() async throws {
        let (dispatcher, session, _) = try makeDispatcher()
        _ = try makeScript("plain.sh", "echo plain script\n", executable: false)

        let result = await dispatcher.run("./plain.sh")

        XCTAssertEqual(result?.exitCode, 0)
        XCTAssertTrue(session.blocks.last?.lines.contains { $0.text == "plain script" } ?? false)
    }

    @MainActor
    func testMissingFileReportsError() async throws {
        let (dispatcher, session, _) = try makeDispatcher()
        dispatcher.mode = .executable

        let result = await dispatcher.run("./missing.sh")

        XCTAssertEqual(result?.exitCode, 127)
        XCTAssertTrue(session.blocks.last?.lines.first?.text.hasPrefix("Файл не знайдено") ?? false)
    }

    @MainActor
    func testAIStrategyReturnsSuggestionWithoutRunningIt() async throws {
        let (dispatcher, session, history) = try makeDispatcher(StubAssistant(expectedTask: "знайди всі pdf"))

        let result = await dispatcher.run("?? знайди всі pdf")

        XCTAssertEqual(result?.exitCode, 0)
        XCTAssertEqual(dispatcher.suggestion?.command, "Get-ChildItem -Recurse -Filter *.pdf")
        XCTAssertEqual(session.blocks.last?.kind, .ai)
        XCTAssertTrue(try history.recent(limit: 10).isEmpty, "запит до AI не є командою і не пишеться в історію")
    }

    @MainActor
    func testAIStrategyMarksDangerousCommands() async throws {
        var stub = StubAssistant()
        stub.suggestion = CommandSuggestion(command: "Remove-Item ./build -Recurse -Force",
                                            explanation: "Видаляє папку build.", dangerous: false)
        let (dispatcher, _, _) = try makeDispatcher(stub)

        await dispatcher.run("?? видали папку build")

        XCTAssertEqual(dispatcher.suggestion?.dangerous, true, "власна перевірка доповнює оцінку моделі")
    }

    @MainActor
    func testAIErrorIsShownWithHint() async throws {
        var stub = StubAssistant()
        stub.error = .notRunning("http://localhost:11434")
        let (dispatcher, session, _) = try makeDispatcher(stub)

        let result = await dispatcher.run("?? скільки місця займає Downloads")

        XCTAssertEqual(result?.exitCode, 1)
        XCTAssertNil(dispatcher.suggestion)
        XCTAssertTrue(session.blocks.last?.lines.contains { $0.text.contains("brew services start ollama") } ?? false)
    }

    @MainActor
    func testShellLikeSplitting() {
        XCTAssertEqual(ExecutableStrategy.split(#"'/tmp/a b/x.sh' one "two three" four\ five"#),
                       ["/tmp/a b/x.sh", "one", "two three", "four five"])
        XCTAssertEqual(ExecutableStrategy.split("  ./run.sh   ''  "), ["./run.sh", ""])
    }

    @MainActor
    func testOllamaResponseIsParsed() throws {
        let json = #"""
        {"model":"qwen2.5-coder:7b","message":{"role":"assistant",
         "content":"{\"command\":\"Get-Date\",\"explanation\":\"Показує дату.\",\"dangerous\":false}"},"done":true}
        """#
        let suggestion = try OllamaClient.parse(Data(json.utf8))
        XCTAssertEqual(suggestion, CommandSuggestion(command: "Get-Date", explanation: "Показує дату.", dangerous: false))
    }

    @MainActor
    func testDangerousCommandCheck() {
        XCTAssertTrue(DangerousCommand.check("Remove-Item ~/old -Recurse"))
        XCTAssertTrue(DangerousCommand.check("sudo rm -rf /tmp/x"))
        XCTAssertFalse(DangerousCommand.check("Get-ChildItem -Recurse -Filter *.pdf"))
        XCTAssertFalse(DangerousCommand.check("git status 2>&1"))
    }
}
