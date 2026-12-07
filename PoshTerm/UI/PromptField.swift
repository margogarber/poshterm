import AppKit
import SwiftUI

/// Рядок вводу команди. NSTextField замість TextField, бо треба перехоплювати
/// Enter (виконати), ↑↓ (історія з БД), Tab (доповнення) і Esc (очистити) до того, як їх обробить поле.
struct PromptField: NSViewRepresentable {
    @Binding var text: String
    var font: NSFont
    var textColor: NSColor
    /// Курсор і виділення — продукт `CursorStyle` поточної теми (ЛР6).
    var cursorColor: NSColor
    var selectionColor: NSColor
    var placeholder: String
    /// Активна панель розділеного вікна: її поле отримує фокус клавіатури.
    var isActive: Bool = true
    var onSubmit: () -> Void
    /// `true` — старіша команда (↑), `false` — новіша (↓). Повертає текст для поля або nil.
    var onHistory: (_ older: Bool) -> String?
    var onEscape: () -> Void
    /// Поле отримало фокус (клік) — панель стає активною.
    var onFocus: () -> Void = {}
    /// Курсова: Tab — варіанти доповнення для тексту і позиції курсора (UTF-16). `nil` — доповнення немає.
    var onComplete: (@MainActor (String, Int) async -> CompletionResult?)? = nil
    /// Курсова: → у кінці рядка — прийняти підказку з історії; повертає текст або nil.
    var onAcceptSuggestion: (() -> String?)? = nil
    /// ЛР8: кольори синтаксису для тексту в полі (інтерпретатор PowerShell / zsh).
    var colorize: (String) -> [(range: NSRange, color: NSColor)] = { _ in [] }

    func makeCoordinator() -> Coordinator { Coordinator(self) }

    func makeNSView(context: Context) -> PromptTextField {
        let field = PromptTextField()
        field.isBordered = false
        field.drawsBackground = false
        field.focusRingType = .none
        field.usesSingleLineMode = true
        field.lineBreakMode = .byClipping
        field.cell?.isScrollable = true
        field.cell?.wraps = false
        field.isAutomaticTextCompletionEnabled = false
        field.delegate = context.coordinator
        field.autofocus = isActive
        context.coordinator.wasActive = isActive
        return field
    }

    func updateNSView(_ field: PromptTextField, context: Context) {
        context.coordinator.parent = self
        if field.stringValue != text {
            if let editor = field.currentEditor() as? NSTextView {
                editor.string = text
                editor.setSelectedRange(NSRange(location: (text as NSString).length, length: 0))
            } else {
                field.stringValue = text
            }
        }
        field.font = font
        field.textColor = textColor
        field.placeholderAttributedString = NSAttributedString(
            string: placeholder,
            attributes: [.font: font, .foregroundColor: textColor.withAlphaComponent(0.4)])
        if let editor = field.currentEditor() as? NSTextView {
            context.coordinator.style(editor)
            context.coordinator.highlight(editor)
        }
        field.onFocus = onFocus
        // Панель щойно стала активною (⌘], нова вкладка, повернута панель) — переводимо фокус сюди.
        if isActive, !context.coordinator.wasActive {
            field.perform(#selector(PromptTextField.requestFocus), with: nil, afterDelay: 0)
        }
        context.coordinator.wasActive = isActive
    }

    @MainActor
    final class Coordinator: NSObject, NSTextFieldDelegate {
        var parent: PromptField
        var wasActive = false
        private var completionTask: Task<Void, Never>?
        /// Що замінювати, коли користувач обере пункт меню доповнення.
        private var menuContext: (result: CompletionResult, base: String, textView: NSTextView)?

        init(_ parent: PromptField) {
            self.parent = parent
        }

        func controlTextDidChange(_ notification: Notification) {
            guard let field = notification.object as? NSTextField else { return }
            parent.text = field.stringValue
            if let editor = field.currentEditor() as? NSTextView { highlight(editor) }
        }

        func controlTextDidBeginEditing(_ notification: Notification) {
            if let editor = notification.userInfo?["NSFieldEditor"] as? NSTextView {
                style(editor)
                highlight(editor)
            }
        }

        /// Підсвічування тимчасовими атрибутами менеджера розкладки: вони лише малюються
        /// і не змінюють сам текст поля (ні stringValue, ні стек скасування ⌘Z).
        func highlight(_ editor: NSTextView) {
            guard let layoutManager = editor.layoutManager else { return }
            let text = editor.string
            let length = (text as NSString).length
            let whole = NSRange(location: 0, length: length)
            layoutManager.removeTemporaryAttribute(.foregroundColor, forCharacterRange: whole)
            guard length > 0 else { return }
            for (range, color) in parent.colorize(text) where NSMaxRange(range) <= length {
                layoutManager.addTemporaryAttribute(.foregroundColor, value: color, forCharacterRange: range)
            }
        }

        func style(_ editor: NSTextView) {
            editor.insertionPointColor = parent.cursorColor
            editor.selectedTextAttributes = [.backgroundColor: parent.selectionColor,
                                             .foregroundColor: parent.textColor]
        }

        func control(_ control: NSControl, textView: NSTextView, doCommandBy selector: Selector) -> Bool {
            switch selector {
            case #selector(NSResponder.insertNewline(_:)):
                parent.onSubmit()
                return true
            case #selector(NSResponder.moveUp(_:)):
                replace(in: textView, with: parent.onHistory(true))
                return true
            case #selector(NSResponder.moveDown(_:)):
                replace(in: textView, with: parent.onHistory(false))
                return true
            case #selector(NSResponder.moveRight(_:)):
                let selection = textView.selectedRange()
                guard selection.length == 0, selection.location == (textView.string as NSString).length,
                      let suggestion = parent.onAcceptSuggestion?() else { return false }
                replace(in: textView, with: suggestion)
                return true
            case #selector(NSResponder.insertTab(_:)):
                complete(in: textView)
                return true
            case #selector(NSResponder.cancelOperation(_:)):
                parent.onEscape()
                return true
            default:
                return false
            }
        }

        // MARK: - Tab-доповнення (курсова)

        /// Запит варіантів у фоні: поле не блокується, а застарілу відповідь (текст уже змінився) відкидаємо.
        private func complete(in textView: NSTextView) {
            guard let onComplete = parent.onComplete else {
                NSSound.beep()
                return
            }
            let text = textView.string
            let cursor = textView.selectedRange().location
            completionTask?.cancel()
            completionTask = Task { [weak self, weak textView] in
                let result = await onComplete(text, cursor)
                guard !Task.isCancelled, let self, let textView, textView.string == text else { return }
                self.present(result, in: textView, original: text)
            }
        }

        /// Один варіант — вставляємо одразу; кілька — дописуємо спільний початок і показуємо меню.
        private func present(_ result: CompletionResult?, in textView: NSTextView, original: String) {
            guard var result, let first = result.items.first else {
                NSSound.beep()
                return
            }
            if result.items.count == 1 {
                let applied = result.applying(first.text, to: original)
                set(applied.text, cursor: applied.cursor, in: textView)
                return
            }
            var base = original
            let length = (original as NSString).length
            let typed = (original as NSString).substring(with: NSIntersectionRange(result.replacement,
                                                                                    NSRange(location: 0, length: length)))
            let prefix = result.commonPrefix
            if prefix.count > typed.count {
                let applied = result.applying(prefix, to: original)
                set(applied.text, cursor: applied.cursor, in: textView)
                base = applied.text
                result.replacement.length = (prefix as NSString).length
            }
            showMenu(result, base: base, in: textView)
        }

        /// Системне меню під словом, що доповнюється: ↑↓, Enter, Esc і пошук набором працюють «з коробки».
        private func showMenu(_ result: CompletionResult, base: String, in textView: NSTextView) {
            let menu = NSMenu()
            menu.autoenablesItems = false
            menu.font = parent.font
            for item in result.items {
                let menuItem = NSMenuItem(title: item.title, action: #selector(chooseCompletion(_:)), keyEquivalent: "")
                menuItem.target = self
                menuItem.representedObject = item.text
                menuItem.image = NSImage(systemSymbolName: item.kind.symbol, accessibilityDescription: item.kind.rawValue)
                if !item.toolTip.isEmpty { menuItem.toolTip = item.toolTip }
                menu.addItem(menuItem)
            }
            menuContext = (result, base, textView)

            var point = NSPoint(x: 0, y: textView.bounds.maxY)
            if let window = textView.window {
                let screenRect = textView.firstRect(forCharacterRange: NSRange(location: result.replacement.location, length: 0),
                                                    actualRange: nil)
                let local = textView.convert(window.convertFromScreen(screenRect), from: nil)
                point = NSPoint(x: local.minX, y: textView.isFlipped ? local.maxY + 4 : local.minY - 4)
            }
            menu.popUp(positioning: nil, at: point, in: textView)
        }

        @objc private func chooseCompletion(_ sender: NSMenuItem) {
            guard let context = menuContext, let text = sender.representedObject as? String else { return }
            menuContext = nil
            let applied = context.result.applying(text, to: context.base)
            set(applied.text, cursor: applied.cursor, in: context.textView)
        }

        private func set(_ value: String, cursor: Int, in textView: NSTextView) {
            textView.string = value
            textView.setSelectedRange(NSRange(location: cursor, length: 0))
            parent.text = value
            highlight(textView)
        }

        private func replace(in textView: NSTextView, with value: String?) {
            guard let value else { return }
            textView.string = value
            textView.setSelectedRange(NSRange(location: (value as NSString).length, length: 0))
            parent.text = value
            highlight(textView)
        }
    }
}

/// Поле само отримує фокус, щойно вікно відкрилось — можна одразу друкувати.
final class PromptTextField: NSTextField {
    /// Брати фокус при появі у вікні (лише поле активної панелі).
    var autofocus = true
    var onFocus: (() -> Void)?

    override func viewDidMoveToWindow() {
        super.viewDidMoveToWindow()
        if window != nil, autofocus { perform(#selector(takeFocus), with: nil, afterDelay: 0) }
    }

    override func becomeFirstResponder() -> Bool {
        let accepted = super.becomeFirstResponder()
        if accepted {
            // Не змінюємо стан SwiftUI посеред оновлення вигляду.
            perform(#selector(notifyFocus), with: nil, afterDelay: 0)
        }
        return accepted
    }

    @objc private func notifyFocus() {
        onFocus?()
    }

    /// Фокус у це поле, якщо воно ще не редагується.
    @objc func requestFocus() {
        guard currentEditor() == nil else { return }
        window?.makeFirstResponder(self)
    }

    @objc private func takeFocus() {
        window?.makeFirstResponder(self)
    }
}
