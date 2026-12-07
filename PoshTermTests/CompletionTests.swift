import XCTest
@testable import PoshTerm

/// Курсова: Tab-автодоповнення через TabExpansion2.
@MainActor
final class CompletionTests: XCTestCase {
    func testParsesTabExpansionJSON() throws {
        let json = #"{"index":0,"length":6,"items":[{"text":"Get-ChildItem","title":"Get-ChildItem","kind":"Command","tip":"Get-ChildItem [[-Path] <string[]>]"},{"text":"Get-Children","title":"Get-Children","kind":"Command","tip":"Get-Children"}]}"#
        let result = try XCTUnwrap(PwshCompletionService.parse(json))
        XCTAssertEqual(result.replacement, NSRange(location: 0, length: 6))
        XCTAssertEqual(result.items.map(\.text), ["Get-ChildItem", "Get-Children"])
        XCTAssertEqual(result.items[0].kind, .command)
        XCTAssertEqual(result.items[1].toolTip, "", "підказка, що повторює текст, не показується")
        XCTAssertNil(PwshCompletionService.parse("not json"))
    }

    func testCommonPrefixAndApplying() {
        let result = CompletionResult(replacement: NSRange(location: 14, length: 2), items: [
            CompletionItem(text: "-Recurse", title: "Recurse", kind: .parameterName, toolTip: ""),
            CompletionItem(text: "-ReadCount", title: "ReadCount", kind: .parameterName, toolTip: ""),
        ])
        XCTAssertEqual(result.commonPrefix, "-Re")
        let applied = result.applying("-Recurse", to: "Get-ChildItem -R *.pdf")
        XCTAssertEqual(applied.text, "Get-ChildItem -Recurse *.pdf")
        XCTAssertEqual(applied.cursor, 22)
    }

    func testQuotingForPowerShell() {
        XCTAssertEqual(PwshCompletionService.quoted("it's"), "'it''s'")
        let script = PwshCompletionService.script(input: "Get-Ch", cursor: 6, directory: "/tmp/a'b", marker: "M")
        XCTAssertTrue(script.contains("-LiteralPath '/tmp/a''b'"))
        XCTAssertTrue(script.contains("-inputScript 'Get-Ch' -cursorColumn 6"))
        XCTAssertTrue(script.hasSuffix("'M'\n\n"), "порожній рядок у кінці потрібен для -Command -")
    }

    /// Справжній pwsh: на Mac без PowerShell тест пропускається.
    func testCompletesCmdletWithRealPwsh() async throws {
        guard PwshProcess.locate() != nil else { throw XCTSkip("pwsh не встановлено") }
        let service = PwshCompletionService()
        let result = await service.complete("Get-ChildI", cursor: 10, directory: NSTemporaryDirectory())
        let items = try XCTUnwrap(result).items.map(\.text)
        XCTAssertTrue(items.contains("Get-ChildItem"), "отримано: \(items)")
    }
}
