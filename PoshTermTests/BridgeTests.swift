import XCTest
@testable import PoshTerm

/// Патерн «Міст» (ЛР7): абстракція (`InteractiveSession`, `PrivateSession`) працює з будь-якою
/// реалізацією (`LocalPwshBackend`, `SandboxPwshBackend`, `DemoBackend`) через протокол `SessionBackend`.
final class BridgeTests: XCTestCase {
    @MainActor
    private func waitUntilIdle(_ session: TerminalSession, timeout: TimeInterval = 20) async throws {
        let deadline = Date().addingTimeInterval(timeout)
        while session.state != .idle {
            if case .failed(let message) = session.state { return XCTFail(message) }
            if Date() > deadline { return XCTFail("бекенд не відповів за \(Int(timeout)) с") }
            try await Task.sleep(for: .milliseconds(30))
        }
    }

    /// Та сама сесія і той самий код диспетчера дають однаковий результат з різними реалізаціями.
    @MainActor
    func testSameAbstractionWorksWithEveryBackend() async throws {
        var backends: [any SessionBackend] = [DemoBackend()]
        if let pwsh = PwshProcess.locate() { backends.append(LocalPwshBackend(pwshURL: pwsh)) }

        for backend in backends {
            let history = SQLiteHistoryRepository(try AppDatabase.inMemory())
            let session = InteractiveSession(history: history, directory: NSTemporaryDirectory(), backend: backend)
            let dispatcher = CommandDispatcher(session: session, assistant: StubAssistant())
            defer { session.shutdown() }
            try await waitUntilIdle(session)

            await dispatcher.run("Write-Output 'PoshTerm 42'")

            let block = try XCTUnwrap(session.blocks.last, "\(backend.kind)")
            XCTAssertEqual(block.exitCode, 0, "\(backend.kind)")
            XCTAssertTrue(block.lines.contains { $0.text == "PoshTerm 42" }, "\(backend.kind): \(block.lines)")
            XCTAssertEqual(try history.recent(limit: 1).first?.command, "Write-Output 'PoshTerm 42'")
        }
    }

    @MainActor
    func testDemoBackendKeepsDirectoryAndReportsErrors() async throws {
        let history = SQLiteHistoryRepository(try AppDatabase.inMemory())
        let session = InteractiveSession(history: history, backend: DemoBackend())
        let dispatcher = CommandDispatcher(session: session, assistant: StubAssistant())
        try await waitUntilIdle(session)
        XCTAssertEqual(session.prompt, "PS ~>", "«~» — домашня папка самого бекенду")

        await dispatcher.run("Set-Location Documents")
        XCTAssertEqual(session.workingDirectory, "/Users/demo/Documents")
        XCTAssertEqual(session.prompt, "PS ~/Documents>")

        await dispatcher.run("Get-Content ./no-such-file.txt")
        XCTAssertEqual(session.blocks.last?.exitCode, 1)
        XCTAssertEqual(session.blocks.last?.lines.first?.isError, true)
        XCTAssertEqual(try history.recent(limit: 1).first?.exitCode, 1)
    }

    /// Уточнена абстракція: приватна сесія з тим самим бекендом нічого не пише в БД.
    @MainActor
    func testPrivateSessionDoesNotWriteHistory() async throws {
        let history = SQLiteHistoryRepository(try AppDatabase.inMemory())
        let session = PrivateSession(history: history, backend: DemoBackend())
        let dispatcher = CommandDispatcher(session: session, assistant: StubAssistant())
        try await waitUntilIdle(session)
        XCTAssertTrue(session.blocks.contains { $0.lines.contains { $0.text.hasPrefix("Приватна сесія") } })

        await dispatcher.run("Write-Output token-123")
        await dispatcher.run("Get-Location")
        await dispatcher.run("Get-Location")

        XCTAssertEqual(session.blocks.last?.exitCode, 0)
        XCTAssertTrue(try history.recent(limit: 10).isEmpty, "приватні команди не потрапляють у БД")
        XCTAssertEqual(session.recentCommands(), ["Get-Location", "Write-Output token-123"])
    }

    /// Заміна реалізації під час роботи: вивід лишається, змінюється лише бекенд.
    @MainActor
    func testSwitchBackendKeepsBlocksAndCanBeUndone() async throws {
        let history = SQLiteHistoryRepository(try AppDatabase.inMemory())
        let session = InteractiveSession(history: history, backend: DemoBackend())
        let pane = TerminalPane(
            dispatcher: CommandDispatcher(session: session, assistant: StubAssistant()),
            makeBackend: { kind -> any SessionBackend in
                if kind == .demo { return DemoBackend() }
                return LocalPwshBackend(pwshURL: nil)
            })
        let center = CommandCenter(workspace: WorkspaceModel { _ in pane })
        try await waitUntilIdle(session)
        await pane.dispatcher.run("Write-Output before")
        let firstBlock = try XCTUnwrap(session.blocks.last)

        let demoCommand = try XCTUnwrap(center.command(id: "backend.demo"))
        XCTAssertFalse(demoCommand.isEnabled, "демо вже активне")
        XCTAssertTrue(center.perform(id: "backend.local"))
        XCTAssertEqual(session.backendKind, .local)
        XCTAssertTrue(session.blocks.contains(firstBlock), "попередній вивід не губиться")
        XCTAssertEqual(session.state, .failed("PowerShell 7 (pwsh) не знайдено"))

        XCTAssertEqual(center.invoker.undoTitle, "Бекенд: Локальний pwsh")
        XCTAssertTrue(center.invoker.undoLast())
        XCTAssertEqual(session.backendKind, .demo)
        try await waitUntilIdle(session)
        await pane.dispatcher.run("Write-Output after")
        XCTAssertTrue(session.blocks.last?.lines.contains { $0.text == "after" } ?? false)
    }

    /// Пісочниця: справжній pwsh, але «~» — тимчасова папка з навчальними файлами, яка зникає після закриття.
    @MainActor
    func testSandboxBackendRunsInTemporaryFolderAndCleansUp() async throws {
        guard let pwsh = PwshProcess.locate() else { throw XCTSkip("pwsh не встановлено") }
        let root = FileManager.default.temporaryDirectory.appendingPathComponent("poshterm-lab7-\(UUID().uuidString)")
        defer { try? FileManager.default.removeItem(at: root) }
        let backend = SandboxPwshBackend(pwshURL: pwsh, root: root)
        let session = InteractiveSession(history: SQLiteHistoryRepository(try AppDatabase.inMemory()), backend: backend)
        let dispatcher = CommandDispatcher(session: session, assistant: StubAssistant())
        try await waitUntilIdle(session)

        let folder = try XCTUnwrap(backend.folder)
        XCTAssertEqual(session.prompt, "PS ~>")
        await dispatcher.run("Remove-Item -Recurse ~/notes; (Get-ChildItem ~ -Name) -join ','")
        let listing = try XCTUnwrap(session.blocks.last?.lines.last?.text)
        XCTAssertTrue(listing.contains("README.txt"), listing)
        XCTAssertFalse(listing.contains("notes"), "видалено лише в пісочниці: \(listing)")

        session.shutdown()
        XCTAssertFalse(FileManager.default.fileExists(atPath: folder.path), "папка пісочниці прибрана")
    }

    /// ⇧⌘N: приватна вкладка; її split теж приватний; скасування закриває вкладку.
    @MainActor
    func testPrivateTabCommand() throws {
        let history = SQLiteHistoryRepository(try AppDatabase.inMemory())
        let make: @MainActor (String?, Bool) -> TerminalPane = { directory, isPrivate in
            let folder = directory ?? NSTemporaryDirectory()
            let session: TerminalSession = isPrivate
                ? PrivateSession(history: history, directory: folder, backend: DemoBackend())
                : InteractiveSession(history: history, directory: folder, backend: DemoBackend())
            return TerminalPane(dispatcher: CommandDispatcher(session: session, assistant: StubAssistant()))
        }
        let workspace = WorkspaceModel(makePane: { make($0, false) }, makePrivatePane: { make($0, true) })
        let center = CommandCenter(workspace: workspace)
        XCTAssertFalse(workspace.activePane.session.isPrivate)

        XCTAssertTrue(center.perform(id: "layout.newPrivateTab"))
        XCTAssertEqual(workspace.tabs.count, 2)
        XCTAssertTrue(workspace.activePane.session.isPrivate)
        XCTAssertTrue(center.perform(id: "layout.split"))
        XCTAssertTrue(workspace.selectedTab.panes.allSatisfy { $0.session.isPrivate })

        XCTAssertTrue(center.invoker.undoLast())   // split
        XCTAssertTrue(center.invoker.undoLast())   // приватна вкладка
        XCTAssertEqual(workspace.tabs.count, 1)
        XCTAssertEqual(center.command(id: "layout.newPrivateTab")?.shortcut?.symbol, "⇧⌘N")
    }
}
