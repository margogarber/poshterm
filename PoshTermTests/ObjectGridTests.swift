import XCTest
@testable import PoshTerm

/// Курсова: :grid — результат команди PowerShell таблицею (заміна Out-GridView).
@MainActor
final class ObjectGridTests: XCTestCase {
    func testGridDirectiveKeepsWholeCommand() throws {
        let expression = try DirectiveParser.parse(":grid Get-Process | Sort-Object CPU; Get-Date")
        XCTAssertEqual((expression as? GridDirective)?.command, "Get-Process | Sort-Object CPU; Get-Date")
        XCTAssertThrowsError(try DirectiveParser.parse(":grid"))
    }

    func testParsesTableAndError() throws {
        let table = try PwshCompletionService.parseTable(
            #"{"columns":["Name","Length"],"rows":[["a.txt","10"],["b.txt","2"]],"more":true}"#,
            command: "Get-ChildItem").get()
        XCTAssertEqual(table.columns, ["Name", "Length"])
        XCTAssertEqual(table.rows.count, 2)
        XCTAssertTrue(table.isTruncated)

        guard case .failure(let error) = PwshCompletionService.parseTable(#"{"error":"boom"}"#, command: "x") else {
            return XCTFail("очікували помилку")
        }
        XCTAssertEqual(error.message, "boom")
    }

    func testCsvAndSorting() {
        let table = ObjectTable(command: "x", columns: ["Name", "Note"], rows: [["a", "1, 2"], ["b", "say \"hi\""]])
        XCTAssertEqual(table.csv(), "Name,Note\na,\"1, 2\"\nb,\"say \"\"hi\"\"\"")
        XCTAssertTrue(ObjectGridTable.ascending("9", "10"), "числа порівнюються як числа")
        XCTAssertTrue(ObjectGridTable.ascending("file2", "file10"))
        XCTAssertEqual(ObjectGridTable.visibleRows(table, filter: "HI").count, 1)
    }

    /// Справжній pwsh: файли папки — з колонками як у Get-ChildItem.
    func testFilesBecomeRowsWithRealPwsh() async throws {
        guard PwshProcess.locate() != nil else { throw XCTSkip("pwsh не встановлено") }
        let folder = FileManager.default.temporaryDirectory.appendingPathComponent("poshterm-grid-\(UUID().uuidString)")
        try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: folder) }
        for name in ["one.txt", "two.txt", "three.txt"] {
            try Data("hello".utf8).write(to: folder.appendingPathComponent(name))
        }

        let service = PwshCompletionService()
        let table = try await service.table(for: "Get-ChildItem", directory: folder.path).get()
        XCTAssertEqual(table.columns, ["Mode", "LastWriteTime", "Length", "Name"])
        XCTAssertEqual(Set(table.rows.map { $0[3] }), ["one.txt", "two.txt", "three.txt"])

        let numbers = try await service.table(for: "1..3", directory: folder.path).get()
        XCTAssertEqual(numbers.columns, ["Value"])
        XCTAssertEqual(numbers.rows, [["1"], ["2"], ["3"]])
    }
}
