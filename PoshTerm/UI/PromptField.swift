import AppKit
import SwiftUI

/// Рядок вводу команди. NSTextField замість TextField, бо треба перехоплювати
/// Enter (виконати), ↑↓ (історія з БД) і Esc (очистити) до того, як їх обробить поле.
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
            case #selector(NSResponder.cancelOperation(_:)):
                parent.onEscape()
                return true
            default:
                return false
            }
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
