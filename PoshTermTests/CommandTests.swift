import XCTest
@testable import PoshTerm

/// Патерн «Команда»: команди вкладок і панелей, скасування, журнал ініціатора
/// і один каталог команд для меню, кнопок і палітри.
final class CommandTests: XCTestCase {
    /// Окрема тимчасова папка для кожного тесту — стартова папка сесій.
    private let folder = FileManager.default.temporaryDirectory
        .appendingPathComponent("poshterm-lab5-\(UUID().uuidString)", isDirectory: true)

    override func tearDown() {
        try? FileManager.default.removeItem(at: folder)
        super.tearDown()
    }

    /// Панелі без pwsh: команди вкладок, split, «Файл» і «AI» працюють і без PowerShell.
    @MainActor
    private func makeCenter(undoLimit: Int = 20) throws -> CommandCenter {
        try makeCenterAndHistory(undoLimit: undoLimit).center
    }

    @MainActor
    private func makeCenterAndHistory(undoLimit: Int = 20) throws
        -> (center: CommandCenter, history: SQLiteHistoryRepository) {
        try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
        let history = SQLiteHistoryRepository(try AppDatabase.inMemory())
        let start = folder.path
        let workspace = WorkspaceModel { directory in
            let session = InteractiveSession(history: history, directory: directory ?? start, backend: LocalPwshBackend(pwshURL: nil))
            return TerminalPane(dispatcher: CommandDispatcher(session: session, assistant: StubAssistant()))
        }
        return (CommandCenter(workspace: workspace, invoker: CommandInvoker(undoLimit: undoLimit)), history)
    }

    @MainActor
    func testCatalogHasUniqueIdsAndShortcuts() throws {
        let center = try makeCenter()
        let commands = center.commands
        XCTAssertEqual(Set(commands.map(\.id)).count, commands.count, "ідентифікатори команд мають бути унікальні")
        let shortcuts = commands.compactMap(\.shortcut).map(\.symbol)
        XCTAssertEqual(Set(shortcuts).count, shortcuts.count, "одна гаряча клавіша — одна команда")
        XCTAssertGreaterThanOrEqual(commands.count, 10)
        XCTAssertEqual(center.command(id: "layout.split")?.shortcut?.symbol, "⌘D")
        XCTAssertEqual(center.command(id: "history.palette")?.shortcut?.symbol, "⇧⌘P")
    }

    @MainActor
    func testNewTabOpensInActivePaneFolderAndUndoClosesIt() throws {
        let center = try makeCenter()
        let workspace = center.workspace
        let first = workspace.activePane

        XCTAssertTrue(center.perform(id: "layout.newTab"))
        XCTAssertEqual(workspace.tabs.count, 2)
        XCTAssertEqual(workspace.selectedIndex, 1)
        XCTAssertEqual(workspace.activePane.session.workingDirectory, first.session.workingDirectory)
        let opened = workspace.activePane

        XCTAssertEqual(center.invoker.undoTitle, "Нова вкладка")
        XCTAssertTrue(center.invoker.undoLast())
        XCTAssertEqual(workspace.tabs.count, 1)
        XCTAssertEqual(workspace.activePane.id, first.id)
        XCTAssertTrue(opened.isClosed, "скасована вкладка завершує свій процес")
    }

    @MainActor
    func testSplitIsLimitedToTwoPanesAndFocusMovesBetweenThem() throws {
        let center = try makeCenter()
        let workspace = center.workspace
        let left = workspace.activePane
        XCTAssertFalse(center.command(id: "layout.focusNext")!.isEnabled)

        XCTAssertTrue(center.perform(id: "layout.split"))
        XCTAssertEqual(workspace.selectedTab.panes.count, 2)
        let right = workspace.activePane
        XCTAssertNotEqual(left.id, right.id, "нова панель стає активною")

        XCTAssertFalse(center.command(id: "layout.split")!.isEnabled)
        XCTAssertFalse(center.perform(id: "layout.split"), "ініціатор не виконує недоступну команду")
        XCTAssertEqual(workspace.selectedTab.panes.count, 2)

        XCTAssertTrue(center.perform(id: "layout.focusNext"))
        XCTAssertEqual(workspace.activePane.id, left.id)
        XCTAssertTrue(center.perform(id: "layout.focusNext"))
        XCTAssertEqual(workspace.activePane.id, right.id)
    }

    @MainActor
    func testClosedPaneIsRestoredWithTheSameSessionOnUndo() async throws {
        let center = try makeCenter()
        let workspace = center.workspace
        XCTAssertFalse(center.command(id: "layout.closePane")!.isEnabled, "останню панель вікна не закриваємо")

        center.perform(id: "layout.split")
        let right = workspace.activePane
        right.session.write("вивід, який не має загубитися", isError: false)
        let blocks = right.session.blocks

        XCTAssertTrue(center.perform(id: "layout.closePane"))
        XCTAssertEqual(workspace.allPanes.count, 1)
        XCTAssertFalse(right.isClosed, "поки команду можна скасувати, процес живий")

        XCTAssertTrue(center.perform(id: "history.undo"))
        XCTAssertEqual(workspace.selectedTab.panes.map(\.id).last, right.id, "панель на своєму місці")
        XCTAssertEqual(workspace.activePane.id, right.id)
        XCTAssertEqual(workspace.activePane.session.blocks, blocks)
    }

    @MainActor
    func testClosingLastPaneOfTabClosesTabAndUndoReturnsIt() throws {
        let center = try makeCenter()
        let workspace = center.workspace
        center.perform(id: "layout.newTab")
        let tabID = workspace.selectedTabID

        center.perform(id: "layout.closePane")
        XCTAssertEqual(workspace.tabs.count, 1)
        XCTAssertFalse(workspace.tabs.contains { $0.id == tabID })

        center.invoker.undoLast()
        XCTAssertEqual(workspace.tabs.count, 2)
        XCTAssertEqual(workspace.selectedTabID, tabID)
        XCTAssertEqual(workspace.selectedIndex, 1)
    }

    @MainActor
    func testCommandLeavingUndoStackReleasesClosedPane() throws {
        let center = try makeCenter(undoLimit: 2)
        center.perform(id: "layout.split")
        let closed = center.workspace.activePane
        center.perform(id: "layout.closePane")          // стек: split, close
        XCTAssertFalse(closed.isClosed)

        center.perform(id: "layout.newTab")             // стек: close, newTab
        center.perform(id: "layout.newTab")             // стек: newTab, newTab — close випала
        XCTAssertEqual(center.invoker.undoStack.count, 2)
        XCTAssertTrue(closed.isClosed, "discard() завершує процес закритої панелі")
    }

    @MainActor
    func testClearScreenUndoRestoresOutputBlocks() throws {
        let center = try makeCenter()
        let session = center.workspace.activePane.session
        session.write("рядок до очищення", isError: false)
        let before = session.blocks
        XCTAssertFalse(before.isEmpty)

        XCTAssertTrue(center.perform(id: "session.clear"))
        XCTAssertTrue(session.blocks.isEmpty)
        XCTAssertFalse(center.command(id: "session.clear")!.isEnabled, "нічого очищати")

        XCTAssertTrue(center.perform(id: "history.undo"))
        XCTAssertEqual(session.blocks, before)
        // Журнал: виконання і скасування, без службової команди «Скасувати».
        XCTAssertEqual(center.invoker.log.map(\.title), ["Очистити екран", "Очистити екран"])
        XCTAssertEqual(center.invoker.log.map(\.undone), [false, true])
    }

    @MainActor
    func testModeCommandUndoRestoresPreviousStrategy() throws {
        let center = try makeCenter()
        let dispatcher = center.workspace.activePane.dispatcher
        XCTAssertFalse(center.command(id: "mode.auto")!.isEnabled, "режим уже «Авто»")

        center.perform(id: "mode.ai")
        XCTAssertEqual(dispatcher.mode, .ai)
        XCTAssertEqual(dispatcher.strategy(for: "Get-Date").kind, .ai)

        center.invoker.undoLast()
        XCTAssertEqual(dispatcher.mode, .auto)
    }

    @MainActor
    func testRunInputCommandExecutesThroughInvokerAndIsLogged() async throws {
        let center = try makeCenter()
        let pane = center.workspace.activePane
        let script = folder.appendingPathComponent("hello.sh")
        try "#!/bin/sh\necho \"привіт з $1\"\n".write(to: script, atomically: true, encoding: .utf8)
        try FileManager.default.setAttributes([.posixPermissions: 0o755], ofItemAtPath: script.path)

        pane.input = "./hello.sh PoshTerm"
        let command = RunInputCommand(pane.input, in: pane)
        XCTAssertTrue(center.invoker.execute(command))
        XCTAssertEqual(pane.input, "", "рядок вводу очищується")
        _ = await command.task?.value

        let block = try XCTUnwrap(pane.session.blocks.last)
        XCTAssertEqual(block.exitCode, 0)
        XCTAssertEqual(block.kind, .executable)
        XCTAssertTrue(block.lines.contains { $0.text == "привіт з PoshTerm" })
        XCTAssertEqual(center.invoker.log.last?.title, "Виконати: ./hello.sh PoshTerm")
        XCTAssertFalse(center.invoker.canUndo, "виконану команду не скасовують")
    }

    @MainActor
    func testRerunFromHistoryRepeatsLastCommandInActivePane() async throws {
        let (center, history) = try makeCenterAndHistory()
        let script = folder.appendingPathComponent("count.sh")
        try "#!/bin/sh\necho run\n".write(to: script, atomically: true, encoding: .utf8)
        try FileManager.default.setAttributes([.posixPermissions: 0o755], ofItemAtPath: script.path)
        let first = RunInputCommand("./count.sh", in: center.workspace.activePane)
        center.invoker.execute(first)
        _ = await first.task?.value

        // Повтор — в іншій вкладці: історія спільна, бо береться з БД.
        center.perform(id: "layout.newTab")
        let pane = center.workspace.activePane
        XCTAssertTrue(center.perform(id: "history.rerun"))
        let deadline = Date().addingTimeInterval(10)
        while pane.session.blocks.last?.exitCode == nil, Date() < deadline {
            try await Task.sleep(for: .milliseconds(50))
        }
        XCTAssertEqual(pane.session.blocks.last?.command, "./count.sh")
        XCTAssertEqual(pane.session.blocks.last?.exitCode, 0)
        let entries = try history.recent(limit: 5)
        XCTAssertEqual(entries.first?.source, .history)
        XCTAssertEqual(entries.count, 2)
    }
}
