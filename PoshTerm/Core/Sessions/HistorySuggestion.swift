import Foundation

/// Курсова: підказка з історії під час набору (як autosuggestions у fish і прогноз PSReadLine).
/// Під рядком вводу сірим показується найновіша команда з історії, що починається з набраного;
/// → у кінці рядка вставляє її. Сама команда не виконується, доки не натиснуто Enter.
enum HistorySuggestion {
    static func match(_ input: String, in commands: [String]) -> String? {
        guard input.count >= 2, !input.hasPrefix(" "), !DirectiveParser.isDirective(input) else { return nil }
        return commands.first { $0.hasPrefix(input) && $0 != input }
    }
}
