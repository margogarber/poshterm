import XCTest
@testable import PoshTerm

/// Курсова: перевірка небезпечної команди без змін (-WhatIf).
final class WhatIfPreviewTests: XCTestCase {
    func testButtonOnlyForCmdletsThatSupportWhatIf() throws {
        let cmdlet = try XCTUnwrap(SyntaxHighlighter.analyze("Remove-Item ./old -Recurse").dangerousCommand)
        XCTAssertTrue(DangerRules.supportsWhatIf(cmdlet))
        let native = try XCTUnwrap(SyntaxHighlighter.analyze("rm -rf ./old").dangerousCommand)
        XCTAssertFalse(DangerRules.supportsWhatIf(native), "/bin/rm не знає -WhatIf")
    }

    func testPreviewWrapsWholeLine() {
        XCTAssertEqual(DangerRules.whatIfPreview("Get-ChildItem *.log | Remove-Item"),
                       "& { $WhatIfPreference = $true; Get-ChildItem *.log | Remove-Item }")
    }

    /// Справжній pwsh: папка лишається на місці, а у виводі — опис «What if».
    @MainActor
    func testPreviewDoesNotDeleteAnything() async throws {
        guard let pwsh = PwshProcess.locate() else { throw XCTSkip("pwsh не встановлено") }
        let folder = FileManager.default.temporaryDirectory.appendingPathComponent("poshterm-whatif-\(UUID().uuidString)")
        try FileManager.default.createDirectory(at: folder.appendingPathComponent("inner"), withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: folder) }

        let session = InteractiveSession(history: SQLiteHistoryRepository(try AppDatabase.inMemory()),
                                         backend: LocalPwshBackend(pwshURL: pwsh))
        let dispatcher = CommandDispatcher(session: session, assistant: StubAssistant())
        defer { session.shutdown() }
        let deadline = Date().addingTimeInterval(20)
        while session.state != .idle, Date() < deadline { try await Task.sleep(for: .milliseconds(50)) }

        await dispatcher.run(DangerRules.whatIfPreview("Remove-Item '\(folder.path)' -Recurse"), forcing: .powershell)

        XCTAssertTrue(FileManager.default.fileExists(atPath: folder.path), "папку не мали видалити")
        let output = try XCTUnwrap(session.blocks.last).lines.map(\.text).joined(separator: "\n")
        XCTAssertTrue(output.contains("What if"), "вивід: \(output)")
    }
}
