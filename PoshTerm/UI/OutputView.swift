import AppKit
import SwiftUI

/// Область виводу терміналу: NSTextView (швидко малює великий кольоровий текст),
/// вбудований у SwiftUI через NSViewRepresentable.
struct OutputView: NSViewRepresentable {
    static let inset: CGFloat = 10

    let blocks: [OutputBlock]
    let palette: SyntaxPalette
    let revision: Int
    /// Мова інтерфейсу (ЛР8): інша мова — інші входи вигляду, тож підписи блоків перемальовуються.
    var language: AppLanguage = AppLanguage.current

    final class Coordinator {
        var signature: Int?
    }

    func makeCoordinator() -> Coordinator { Coordinator() }

    func makeNSView(context: Context) -> NSScrollView {
        NSTextView.makeReadOnlyScrollView(inset: Self.inset)
    }

    func updateNSView(_ scrollView: NSScrollView, context: Context) {
        // Перемальовуємо лише коли змінились блоки або тема: вивід приходить рядок за рядком.
        var hasher = Hasher()
        hasher.combine(revision)
        hasher.combine(language.rawValue)   // ЛР8: зміна мови — нові підписи блоків
        hasher.combine(blocks.count)
        if let last = blocks.last {
            hasher.combine(last.id)
            hasher.combine(last.lines.count)
            hasher.combine(last.exitCode)
        }
        let signature = hasher.finalize()
        guard signature != context.coordinator.signature,
              let textView = scrollView.documentView as? NSTextView else { return }
        context.coordinator.signature = signature
        textView.selectedTextAttributes = [.backgroundColor: palette.selection]
        textView.textStorage?.setAttributedString(OutputRenderer.render(blocks, palette: palette))
        textView.scrollToEndOfDocument(nil)
    }
}

/// Перетворює блоки виводу на кольоровий текст:
/// «PS ~/папка> команда» → вивід → «✓ 0 · 12 мс · 14:02:31 · PowerShell» (стратегія виконання).
enum OutputRenderer {
    static func render(_ blocks: [OutputBlock], palette: SyntaxPalette) -> NSAttributedString {
        let result = NSMutableAttributedString()
        let plain: [NSAttributedString.Key: Any] = [.font: palette.font, .foregroundColor: palette.foreground]
        let error: [NSAttributedString.Key: Any] = [.font: palette.font, .foregroundColor: palette.error]

        for (index, block) in blocks.enumerated() {
            if block.isSystem {
                for line in block.lines {
                    let attributes: [NSAttributedString.Key: Any] = [
                        .font: palette.smallFont,
                        .foregroundColor: line.isError ? palette.error : palette.dimmed,
                    ]
                    result.append(NSAttributedString(string: line.text + "\n", attributes: attributes))
                }
                continue
            }
            if index > 0 { result.append(NSAttributedString(string: "\n", attributes: plain)) }

            // Промпт і лексер — мовою оболонки, у якій виконувалась команда (PowerShell або zsh, ЛР8).
            let dialect = block.kind == .directive ? ShellDialect.powershell : block.dialect
            result.append(NSAttributedString(string: block.dialect.prompt(block.directory) + " ",
                                             attributes: [.font: palette.boldFont, .foregroundColor: palette.dimmed]))
            result.append(SyntaxHighlighter.highlight(block.command, palette: palette, dialect: dialect))
            result.append(NSAttributedString(string: "\n", attributes: plain))

            for line in block.lines {
                result.append(NSAttributedString(string: line.text + "\n", attributes: line.isError ? error : plain))
            }
            result.append(footer(for: block, palette: palette))
        }
        return result
    }

    private static func footer(for block: OutputBlock, palette: SyntaxPalette) -> NSAttributedString {
        let small = palette.smallFont
        guard let code = block.exitCode else {
            return NSAttributedString(string: L("⋯ виконується · %@", block.engineTitle) + "\n",
                                      attributes: [.font: small, .foregroundColor: palette.dimmed])
        }
        let footer = NSMutableAttributedString(
            string: code == 0 ? "✓ 0" : L("✗ код %ld", code),
            attributes: [.font: small, .foregroundColor: code == 0 ? palette.success : palette.error])
        let time = block.startedAt.formatted(date: .omitted, time: .standard)
        footer.append(NSAttributedString(string: " · \(formatDuration(block.durationMs ?? 0)) · \(time) · \(block.engineTitle)\n",
                                         attributes: [.font: small, .foregroundColor: palette.dimmed]))
        return footer
    }

    static func formatDuration(_ milliseconds: Int) -> String {
        milliseconds < 1000 ? L("%ld мс", milliseconds) : L("%.1f с", Double(milliseconds) / 1000)
    }
}

/// Нередагований NSTextView для попереднього перегляду кольорів у налаштуваннях.
struct AttributedTextView: NSViewRepresentable {
    let text: NSAttributedString

    func makeNSView(context: Context) -> NSScrollView {
        NSTextView.makeReadOnlyScrollView(inset: 10)
    }

    func updateNSView(_ scrollView: NSScrollView, context: Context) {
        (scrollView.documentView as? NSTextView)?.textStorage?.setAttributedString(text)
    }
}

extension NSTextView {
    /// Прозорий текст тільки для читання з можливістю виділити й скопіювати (⌘C) і шукати (⌘F).
    static func makeReadOnlyScrollView(inset: CGFloat) -> NSScrollView {
        let scrollView = NSTextView.scrollableTextView()
        scrollView.drawsBackground = false
        scrollView.contentView.drawsBackground = false
        scrollView.autohidesScrollers = true
        if let textView = scrollView.documentView as? NSTextView {
            textView.isEditable = false
            textView.isSelectable = true
            textView.isRichText = true
            textView.drawsBackground = false
            textView.textContainerInset = NSSize(width: inset, height: inset)
            textView.isAutomaticLinkDetectionEnabled = false
            textView.usesFindBar = true
            textView.isIncrementalSearchingEnabled = true
        }
        return scrollView
    }
}
