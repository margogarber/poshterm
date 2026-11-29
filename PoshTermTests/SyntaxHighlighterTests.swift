import XCTest
@testable import PoshTerm

/// Спрощене підсвічування (лаба 3): кожен фрагмент має отримати правильний тип токена.
final class SyntaxHighlighterTests: XCTestCase {
    private func kind(of fragment: String, in text: String) -> TokenKind? {
        let range = (text as NSString).range(of: fragment)
        precondition(range.location != NSNotFound, "фрагмента «\(fragment)» немає в тексті")
        return SyntaxHighlighter.spans(in: text)
            .first { NSIntersectionRange($0.range, range).length == range.length }?
            .kind
    }

    func testPipelineWithParametersOperatorsAndNumbers() {
        let line = "Get-ChildItem -Path . | Where-Object Length -gt 1KB"
        XCTAssertEqual(kind(of: "Get-ChildItem", in: line), .cmdlet)
        XCTAssertEqual(kind(of: "-Path", in: line), .parameter)
        XCTAssertEqual(kind(of: "|", in: line), .operator)
        XCTAssertEqual(kind(of: "Where-Object", in: line), .cmdlet)
        XCTAssertEqual(kind(of: "-gt", in: line), .operator)
        XCTAssertEqual(kind(of: "1KB", in: line), .number)
        XCTAssertNil(kind(of: "Length", in: line))
    }

    func testStringWinsOverCmdletAndVariableInside() {
        let line = #"$name = "Get-Item $x" # коментар"#
        XCTAssertEqual(kind(of: "$name", in: line), .variable)
        XCTAssertEqual(kind(of: "=", in: line), .operator)
        XCTAssertEqual(kind(of: #""Get-Item $x""#, in: line), .string)
        XCTAssertEqual(kind(of: "# коментар", in: line), .comment)
    }

    func testKeywordIsNotMatchedInsideCmdletName() {
        let line = "Get-Process; foreach ($p in $list) { }"
        XCTAssertEqual(kind(of: "Get-Process", in: line), .cmdlet)
        XCTAssertEqual(kind(of: "foreach", in: line), .keyword)
        XCTAssertEqual(kind(of: "$p", in: line), .variable)
    }
}
