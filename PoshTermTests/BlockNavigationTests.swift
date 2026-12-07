import SwiftUI
import XCTest
@testable import PoshTerm

/// Курсова: перехід між блоками, копіювання виводу і фільтр «лише помилки».
@MainActor
final class BlockNavigationTests: XCTestCase {
    private func makePane() async throws -> TerminalPane {
        let session = InteractiveSession(history: SQLiteHistoryRepository(try AppDatabase.inMemory()),
                                         backend: DemoBackend())
        let pane = TerminalPane(dispatcher: CommandDispatcher(session: session, assistant: StubAssistant()))
        let deadline = Date().addingTimeInterval(10)
        while session.state != .idle, Date() < deadline { try await Task.sleep(for: .milliseconds(20)) }
        return pane
    }

    func testMoveFocusAndFilterFailures() async throws {
        let pane = try await makePane()
        defer { pane.session.shutdown() }
        await pane.dispatcher.run("Get-Date")
        await pane.dispatcher.run("Get-Item ./no-such-file")
        await pane.dispatcher.run("Get-Location")
        let commands = pane.session.blocks.filter { !$0.isSystem }
        XCTAssertEqual(commands.count, 3)

        XCTAssertTrue(pane.moveBlockFocus(by: -1))
        XCTAssertEqual(pane.focusedBlock?.id, commands[2].id, "⌘↑ без вибору — останній блок")
        XCTAssertTrue(pane.moveBlockFocus(by: -1))
        XCTAssertEqual(pane.focusedBlock?.id, commands[1].id)
        XCTAssertTrue(pane.moveBlockFocus(by: 1))
        XCTAssertEqual(pane.focusedBlock?.id, commands[2].id)
        XCTAssertFalse(pane.moveBlockFocus(by: 1), "далі блоків немає")

        let filter = ToggleFailuresFilterCommand(pane: pane)
        filter.execute()
        XCTAssertTrue(pane.visibleBlocks.allSatisfy { ($0.exitCode ?? 0) != 0 }, "\(pane.visibleBlocks.map(\.command))")
        filter.undo()
        XCTAssertEqual(pane.visibleBlocks.count, pane.session.blocks.count)
    }

    func testCopyOutputOfLastBlock() async throws {
        let pane = try await makePane()
        defer { pane.session.shutdown() }
        await pane.dispatcher.run("Get-Location")
        let saved = NSPasteboard.general.string(forType: .string)
        defer {
            NSPasteboard.general.clearContents()
            if let saved { NSPasteboard.general.setString(saved, forType: .string) }
        }
        let copy = CopyBlockOutputCommand(pane: pane)
        XCTAssertTrue(copy.isEnabled)
        copy.execute()
        XCTAssertEqual(NSPasteboard.general.string(forType: .string),
                       pane.session.blocks.last?.lines.map(\.text).joined(separator: "\n"))
    }

    func testArrowShortcuts() {
        XCTAssertEqual(CommandShortcut(key: "↑").keyEquivalent.character, KeyEquivalent.upArrow.character)
        XCTAssertEqual(CommandShortcut(key: "↑").symbol, "⌘↑")
    }
}
