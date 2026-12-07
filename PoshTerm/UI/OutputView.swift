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
    /// Курсова: блок, до якого перейти (⌘↑ / ⌘↓).
    var focus: (id: UUID, revision: Int)? = nil

    final class Coordinator {
        var signature: Int?
        var focusRevision = 0
        /// Курсова: дописує в NSTextView лише нові рядки замість перемальовування всього виводу.
        let renderer = IncrementalOutputRenderer()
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
        guard let textView = scrollView.documentView as? NSTextView,
              let storage = textView.textStorage else { return }
        defer { scrollToFocus(textView, storage: storage, coordinator: context.coordinator) }
        guard signature != context.coordinator.signature else { return }
        context.coordinator.signature = signature
        textView.selectedTextAttributes = [.backgroundColor: palette.selection]
        // Стиль змінився (тема, мова) — усе заново; інакше лише хвіст, що змінився.
        var style = Hasher()
        style.combine(revision)
        style.combine(language.rawValue)
        storage.beginEditing()
        context.coordinator.renderer.update(storage, blocks: blocks, palette: palette, styleKey: style.finalize())
        storage.endEditing()
        textView.scrollToEndOfDocument(nil)
    }

    /// Курсова: прокрутити до рядка команди вибраного блоку і коротко підсвітити його.
    private func scrollToFocus(_ textView: NSTextView, storage: NSTextStorage, coordinator: Coordinator) {
        guard let focus, focus.revision != coordinator.focusRevision,
              var location = coordinator.renderer.starts[focus.id] else { return }
        coordinator.focusRevision = focus.revision
        let text = storage.string as NSString
        guard location < text.length else { return }
        if text.character(at: location) == 10 { location += 1 }       // порожній рядок-роздільник між блоками
        let line = text.lineRange(for: NSRange(location: min(location, text.length - 1), length: 0))
        textView.scrollRangeToVisible(line)
        textView.showFindIndicator(for: line)
    }
}

/// Курсова — продуктивність виводу.
///
/// Раніше кожен новий рядок перебудовував текст УСІХ блоків (O(n) на рядок, O(n²) на довгий вивід:
/// `Get-ChildItem -Recurse ~` помітно гальмував). Тепер завершені блоки не перемальовуються ніколи,
/// а в блок, що виконується, дописуються лише нові рядки перед його підписом «⋯ виконується».
final class IncrementalOutputRenderer {
    private var styleKey: Int?
    /// Завершені блоки на початку, уже намальовані в тексті, і довжина їхнього тексту (UTF-16).
    private var stableIds: [UUID] = []
    private var stableLength = 0
    /// Блок, що виконується, наприкінці тексту: скільки рядків уже намальовано і довжина підпису.
    private var active: (id: UUID, lineCount: Int, footerLength: Int)?

    /// Скільки разів текст будувався повністю — для тестів.
    private(set) var fullRebuilds = 0
    /// Де в тексті починається кожен блок — для переходу ⌘↑ / ⌘↓.
    private(set) var starts: [UUID: Int] = [:]

    func update(_ text: NSMutableAttributedString, blocks: [OutputBlock], palette: SyntaxPalette, styleKey: Int) {
        let prefixMatches = blocks.count >= stableIds.count
            && zip(blocks, stableIds).allSatisfy { $0.id == $1 }
        if styleKey != self.styleKey || !prefixMatches {
            self.styleKey = styleKey
            text.setAttributedString(NSAttributedString())
            stableIds = []
            stableLength = 0
            active = nil
            starts = [:]
            fullRebuilds += 1
        }

        let tail = blocks[stableIds.count...]
        // Найчастіший випадок: та сама команда ще виконується і дала нові рядки.
        if tail.count == 1, let block = tail.first, block.isRunning,
           let active, active.id == block.id, block.lines.count >= active.lineCount {
            let footerStart = text.length - active.footerLength
            let piece = OutputRenderer.lines(block.lines[active.lineCount...], palette: palette)
            let footer = OutputRenderer.footer(for: block, palette: palette)
            text.replaceCharacters(in: NSRange(location: footerStart, length: active.footerLength), with: piece)
            text.append(footer)
            self.active = (block.id, block.lines.count, footer.length)
            return
        }

        // Інакше перемальовуємо хвіст після завершених блоків.
        text.deleteCharacters(in: NSRange(location: stableLength, length: text.length - stableLength))
        active = nil
        var stillStable = true
        let base = stableIds.count
        for (offset, block) in tail.enumerated() {
            let rendered = OutputRenderer.renderBlock(block, index: base + offset, palette: palette)
            starts[block.id] = text.length
            text.append(rendered.text)
            let finished = block.isSystem || !block.isRunning
            if stillStable, finished {
                stableIds.append(block.id)
                stableLength += rendered.text.length
            } else {
                stillStable = false
                if block.isRunning, offset == tail.count - 1 {
                    active = (block.id, block.lines.count, rendered.footerLength)
                }
            }
        }
    }
}

/// Перетворює блоки виводу на кольоровий текст:
/// «PS ~/папка> команда» → вивід → «✓ 0 · 12 мс · 14:02:31 · PowerShell» (стратегія виконання).
enum OutputRenderer {
    static func render(_ blocks: [OutputBlock], palette: SyntaxPalette) -> NSAttributedString {
        let result = NSMutableAttributedString()
        for (index, block) in blocks.enumerated() {
            result.append(renderBlock(block, index: index, palette: palette).text)
        }
        return result
    }

    /// Один блок; `footerLength` — довжина підпису в кінці (для блоку, що виконується, його замінюють).
    static func renderBlock(_ block: OutputBlock, index: Int,
                            palette: SyntaxPalette) -> (text: NSAttributedString, footerLength: Int) {
        let result = NSMutableAttributedString()
        let plain: [NSAttributedString.Key: Any] = [.font: palette.font, .foregroundColor: palette.foreground]

        if block.isSystem {
            for line in block.lines {
                let attributes: [NSAttributedString.Key: Any] = [
                    .font: palette.smallFont,
                    .foregroundColor: line.isError ? palette.error : palette.dimmed,
                ]
                result.append(NSAttributedString(string: line.text + "\n", attributes: attributes))
            }
            return (result, 0)
        }
        if index > 0 { result.append(NSAttributedString(string: "\n", attributes: plain)) }

        // Промпт і лексер — мовою оболонки, у якій виконувалась команда (PowerShell або zsh, ЛР8).
        let dialect = block.kind == .directive ? ShellDialect.powershell : block.dialect
        result.append(NSAttributedString(string: block.dialect.prompt(block.directory) + " ",
                                         attributes: [.font: palette.boldFont, .foregroundColor: palette.dimmed]))
        result.append(SyntaxHighlighter.highlight(block.command, palette: palette, dialect: dialect))
        result.append(NSAttributedString(string: "\n", attributes: plain))
        result.append(lines(block.lines[...], palette: palette))
        let footer = footer(for: block, palette: palette)
        result.append(footer)
        return (result, footer.length)
    }

    static func lines(_ lines: ArraySlice<OutputLine>, palette: SyntaxPalette) -> NSAttributedString {
        let plain: [NSAttributedString.Key: Any] = [.font: palette.font, .foregroundColor: palette.foreground]
        let error: [NSAttributedString.Key: Any] = [.font: palette.font, .foregroundColor: palette.error]
        let result = NSMutableAttributedString()
        for line in lines {
            let piece = NSMutableAttributedString(string: line.text + "\n", attributes: line.isError ? error : plain)
            // Курсова: кольори ANSI з виводу git, ls -G, brew.
            for span in line.styles where NSMaxRange(span.range) <= piece.length {
                if let color = span.color { piece.addAttribute(.foregroundColor, value: color.color(in: palette), range: span.range) }
                if span.isBold { piece.addAttribute(.font, value: palette.boldFont, range: span.range) }
            }
            result.append(piece)
        }
        return result
    }

    static func footer(for block: OutputBlock, palette: SyntaxPalette) -> NSAttributedString {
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
