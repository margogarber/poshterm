import XCTest
@testable import PoshTerm

/// Курсова: фільтри історії (папка, успішні) і підказка з історії під час набору.
final class HistoryFilterTests: XCTestCase {
    func testFiltersByFolderAndSuccess() throws {
        let history = SQLiteHistoryRepository(try AppDatabase.inMemory())
        func add(_ command: String, _ folder: String, _ code: Int) throws {
            var entry = HistoryEntry(command: command, workingDirectory: folder, source: .typed)
            try history.save(&entry)
            try history.finish(id: try XCTUnwrap(entry.id), exitCode: code, durationMs: 1)
        }
        try add("git status", "/Users/m/poshterm", 0)
        try add("git pushh", "/Users/m/poshterm", 1)
        try add("git log", "/Users/m/other", 0)

        XCTAssertEqual(try history.search(HistoryQuery(text: "git"), limit: 10).count, 3)
        XCTAssertEqual(Set(try history.search(HistoryQuery(directory: "/Users/m/poshterm"), limit: 10).map(\.command)),
                       ["git status", "git pushh"])
        XCTAssertEqual(try history.search(HistoryQuery(text: "git", directory: "/Users/m/poshterm", onlySuccessful: true),
                                          limit: 10).map(\.command), ["git status"])
    }

    func testSuggestionFromHistory() {
        let recent = ["Get-ChildItem -Recurse *.pdf", "Get-Date", "git status"]
        XCTAssertEqual(HistorySuggestion.match("Get-Ch", in: recent), "Get-ChildItem -Recurse *.pdf")
        XCTAssertNil(HistorySuggestion.match("G", in: recent), "одна літера — замало")
        XCTAssertNil(HistorySuggestion.match("Get-Date", in: recent), "уже набрано повністю")
        XCTAssertNil(HistorySuggestion.match(":th", in: [":theme dark"]), "вбудовані команди не підказуємо")
    }
}
