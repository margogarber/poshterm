import XCTest
@testable import PoshTerm

/// Курсова: кольори ANSI з виводу утиліт.
final class AnsiParserTests: XCTestCase {
    func testColorsAreTurnedIntoSpans() {
        let parsed = AnsiParser.parse("\u{1B}[1;34mdocs\u{1B}[0m  \u{1B}[32mREADME.md\u{1B}[m")
        XCTAssertEqual(parsed.text, "docs  README.md")
        XCTAssertEqual(parsed.spans, [
            AnsiSpan(location: 0, length: 4, color: .basic(4), isBold: true),
            AnsiSpan(location: 6, length: 9, color: .basic(2), isBold: false),
        ])
    }

    func testExtendedColorsAndOtherSequences() {
        let parsed = AnsiParser.parse("\u{1B}]0;title\u{07}\u{1B}[2K\u{1B}[38;5;208mпомаранч\u{1B}[38;2;1;2;3mrgb")
        XCTAssertEqual(parsed.text, "помаранчrgb", "OSC і очищення рядка відкидаються")
        XCTAssertEqual(parsed.spans.map(\.color), [.indexed(208), .rgb(1, 2, 3)])
    }

    func testPlainTextAndProgressLines() {
        XCTAssertEqual(AnsiParser.parse("plain").spans, [])
        XCTAssertEqual(AnsiParser.parse("10%\r50%\r100% done").text, "100% done")
    }

    /// Справжній zsh: `ls -G` фарбує папку, і в тексті немає escape-послідовностей.
    @MainActor
    func testZshLsIsColoured() async throws {
        guard let zsh = LocalZshBackend.locate() else { throw XCTSkip("zsh не знайдено") }
        let folder = FileManager.default.temporaryDirectory.appendingPathComponent("poshterm-ansi-\(UUID().uuidString)")
        try FileManager.default.createDirectory(at: folder.appendingPathComponent("subfolder"), withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: folder) }

        let session = InteractiveSession(history: SQLiteHistoryRepository(try AppDatabase.inMemory()),
                                         directory: folder.path, backend: LocalZshBackend(zshURL: zsh))
        let dispatcher = CommandDispatcher(session: session, assistant: StubAssistant())
        defer { session.shutdown() }
        let deadline = Date().addingTimeInterval(20)
        while session.state != .idle, Date() < deadline { try await Task.sleep(for: .milliseconds(50)) }

        await dispatcher.run("ls -G")
        let line = try XCTUnwrap(session.blocks.last?.lines.first { $0.text.contains("subfolder") })
        XCTAssertFalse(line.text.contains("\u{1B}"))
        XCTAssertFalse(line.styles.isEmpty, "папка має бути кольоровою")
    }
}
