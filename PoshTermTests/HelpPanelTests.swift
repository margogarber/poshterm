import XCTest
@testable import PoshTerm

/// Курсова: панель довідки — синтаксис команди від PowerShell.
@MainActor
final class HelpPanelTests: XCTestCase {
    func testParsesSyntax() {
        XCTAssertEqual(PwshCompletionService.parseSyntax(#"{"name":"Get-ChildItem","syntax":"Get-ChildItem [[-Path] <string[]>]"}"#),
                       CommandSyntax(name: "Get-ChildItem", syntax: "Get-ChildItem [[-Path] <string[]>]"))
        XCTAssertNil(PwshCompletionService.parseSyntax("{}"), "невідома команда")
    }

    func testAliasIsResolvedWithRealPwsh() async throws {
        guard PwshProcess.locate() != nil else { throw XCTSkip("pwsh не встановлено") }
        let service = PwshCompletionService()
        let found = await service.syntax(for: "gci")
        let syntax = try XCTUnwrap(found)
        XCTAssertEqual(syntax.name, "Get-ChildItem")
        XCTAssertTrue(syntax.syntax.contains("-Recurse"), syntax.syntax)
    }

    func testToggleIsUndoable() throws {
        let session = InteractiveSession(history: SQLiteHistoryRepository(try AppDatabase.inMemory()), backend: DemoBackend())
        defer { session.shutdown() }
        let pane = TerminalPane(dispatcher: CommandDispatcher(session: session, assistant: StubAssistant()))
        let command = ToggleHelpPanelCommand(pane: pane)
        command.execute()
        XCTAssertTrue(pane.showsHelp)
        command.undo()
        XCTAssertFalse(pane.showsHelp)
    }
}
