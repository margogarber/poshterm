import XCTest
@testable import PoshTerm

/// Курсова: вивід дописується в NSTextView частинами, а результат — той самий, що й повне малювання.
final class OutputPerformanceTests: XCTestCase {
    private let palette = SyntaxPalette(factory: DarkThemeFactory())

    private func line(_ index: Int) -> OutputLine {
        OutputLine(text: "file-\(index).txt   \(index * 17) bytes", isError: index % 97 == 0)
    }

    func testIncrementalTextEqualsFullRender() {
        let renderer = IncrementalOutputRenderer()
        let text = NSMutableAttributedString()
        var blocks: [OutputBlock] = [.system("PoshTerm · test")]
        var first = OutputBlock(command: "Get-Date", directory: "~")
        first.lines = [line(1)]
        first.exitCode = 0
        first.durationMs = 5
        blocks.append(first)
        blocks.append(OutputBlock(command: "Get-ChildItem -Recurse", directory: "~"))

        for chunk in 0..<10 {
            blocks[2].lines += (0..<7).map { line(chunk * 7 + $0) }
            renderer.update(text, blocks: blocks, palette: palette, styleKey: 1)
            XCTAssertEqual(text.string, OutputRenderer.render(blocks, palette: palette).string)
        }
        blocks[2].exitCode = 1
        blocks[2].durationMs = 1200
        renderer.update(text, blocks: blocks, palette: palette, styleKey: 1)
        blocks.append(OutputBlock(command: "Get-Location", directory: "~"))
        renderer.update(text, blocks: blocks, palette: palette, styleKey: 1)
        XCTAssertEqual(text.string, OutputRenderer.render(blocks, palette: palette).string)
        XCTAssertEqual(renderer.fullRebuilds, 1, "після першого малювання текст лише дописується")

        // ⌘K прибрав блоки — тоді текст будується заново.
        blocks.removeFirst(2)
        renderer.update(text, blocks: blocks, palette: palette, styleKey: 1)
        XCTAssertEqual(text.string, OutputRenderer.render(blocks, palette: palette).string)
        XCTAssertEqual(renderer.fullRebuilds, 2)
    }

    /// Заміри для пояснювальної записки: 5000 рядків, що приходять порціями по 50.
    func testMeasureLongOutput() {
        func run(incremental: Bool) -> TimeInterval {
            let renderer = IncrementalOutputRenderer()
            let text = NSMutableAttributedString()
            var block = OutputBlock(command: "Get-ChildItem -Recurse ~", directory: "~")
            let start = Date()
            for chunk in 0..<100 {
                block.lines += (0..<50).map { line(chunk * 50 + $0) }
                if incremental {
                    renderer.update(text, blocks: [block], palette: palette, styleKey: 1)
                } else {
                    text.setAttributedString(OutputRenderer.render([block], palette: palette))
                }
            }
            return Date().timeIntervalSince(start)
        }
        let full = run(incremental: false)
        let incremental = run(incremental: true)
        print(String(format: "PERF output 5000 lines: full=%.3f s, incremental=%.3f s, x%.1f", full, incremental, full / incremental))
        XCTAssertLessThan(incremental, full)
    }
}
