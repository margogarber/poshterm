import XCTest
@testable import PoshTerm

/// Перевірка репозиторіїв на БД у пам'яті (файл на диску не створюється).
final class RepositoryTests: XCTestCase {
    private var database: AppDatabase!

    override func setUpWithError() throws {
        database = try AppDatabase.inMemory()
    }

    func testSeedCreatesDefaultDarkProfileWithAllTokenColors() throws {
        let profiles = SQLiteProfileRepository(database)
        let dark = try profiles.defaultProfile()
        XCTAssertEqual(dark.name, "Dark")
        XCTAssertEqual(try profiles.colors(forProfile: dark.id!).count, TokenKind.allCases.count)
    }

    func testSaveColorUpdatesExistingTokenInsteadOfDuplicating() throws {
        let profiles = SQLiteProfileRepository(database)
        let dark = try profiles.defaultProfile()
        var string = TokenColor(profileId: dark.id!, tokenKind: .string, hex: "#FFAA00")
        try profiles.saveColor(&string)

        let colors = try profiles.colors(forProfile: dark.id!)
        XCTAssertEqual(colors.count, TokenKind.allCases.count)
        XCTAssertEqual(colors.first { $0.tokenKind == .string }?.hex, "#FFAA00")
    }

    func testSetDefaultLeavesExactlyOneDefaultProfile() throws {
        let profiles = SQLiteProfileRepository(database)
        var light = Profile(name: "Light", backgroundHex: "#FFFFFF")
        try profiles.save(&light)
        try profiles.setDefault(id: light.id!)

        XCTAssertEqual(try profiles.defaultProfile().name, "Light")
        XCTAssertEqual(try profiles.all().filter(\.isDefault).count, 1)
    }

    func testHistoryRecentAndSearch() throws {
        let history = SQLiteHistoryRepository(database)
        let now = Date()
        var first = HistoryEntry(command: "Get-ChildItem -Recurse *.pdf", workingDirectory: "~",
                                 startedAt: now.addingTimeInterval(-60))
        var second = HistoryEntry(command: "Set-Location ~/Downloads", workingDirectory: "~",
                                  startedAt: now, source: .ai)
        try history.save(&first)
        try history.save(&second)
        try history.finish(id: first.id!, exitCode: 0, durationMs: 120)

        XCTAssertEqual(try history.recent(limit: 10).map(\.command).first, "Set-Location ~/Downloads")
        XCTAssertEqual(try history.search(text: "childitem", limit: 10).first?.exitCode, 0)
    }

    func testDeletingProfileCascadesToColors() throws {
        let profiles = SQLiteProfileRepository(database)
        var temp = Profile(name: "Temp")
        try profiles.save(&temp)
        var color = TokenColor(profileId: temp.id!, tokenKind: .cmdlet, hex: "#000000")
        try profiles.saveColor(&color)

        try profiles.delete(id: temp.id!)
        XCTAssertTrue(try profiles.colors(forProfile: temp.id!).isEmpty)
    }

    func testHelpCardLookupIgnoresCase() throws {
        let help = SQLiteHelpCardRepository(database)
        XCTAssertNotNil(try help.card(for: "get-childitem"))
    }
}
