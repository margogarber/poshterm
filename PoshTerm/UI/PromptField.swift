import AppKit
import SwiftUI

/// Рядок вводу команди. NSTextField замість TextField, бо треба перехоплювати
/// Enter (виконати), ↑↓ (історія з БД) і Esc (очистити) до того, як їх обробить поле.
struct PromptField: NSViewRepresentable {
    @Binding var text: String
    var font: NSFont
    var textColor: NSColor
    var placeholder: String
    var onSubmit: () -> Void
    /// `true` — старіша команда (↑), `false` — новіша (↓). Повертає текст для поля або nil.
    var onHistory: (_ older: Bool) -> String?
    var onEscape: () -> Void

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
        (field.currentEditor() as? NSTextView)?.insertionPointColor = textColor
    }

    @MainActor
    final class Coordinator: NSObject, NSTextFieldDelegate {
        var parent: PromptField

        init(_ parent: PromptField) {
            self.parent = parent
        }

        func controlTextDidChange(_ notification: Notification) {
            guard let field = notification.object as? NSTextField else { return }
            parent.text = field.stringValue
        }

        func controlTextDidBeginEditing(_ notification: Notification) {
            (notification.userInfo?["NSFieldEditor"] as? NSTextView)?.insertionPointColor = parent.textColor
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
        }
    }
}

/// Поле само отримує фокус, щойно вікно відкрилось — можна одразу друкувати.
final class PromptTextField: NSTextField {
    override func viewDidMoveToWindow() {
        super.viewDidMoveToWindow()
        if window != nil { perform(#selector(takeFocus), with: nil, afterDelay: 0) }
    }

    @objc private func takeFocus() {
        window?.makeFirstResponder(self)
    }
}
