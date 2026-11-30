import Foundation

// Лабораторна робота 8 — патерн «Інтерпретатор» (Interpreter).
//
// Рядок команди розбирається в три кроки:
//   1) лексер (`PowerShellLexer` або `ZshLexer`) ділить текст на лексеми — термінальні символи граматики;
//   2) синтаксичний аналізатор `SyntaxParser` будує з них абстрактне синтаксичне дерево (AST);
//   3) клієнт викликає `interpret(_:)` у корені дерева, і кожен вузол інтерпретує себе в контексті
//      `HighlightContext`: розфарбовує свій фрагмент тексту і записує, яку команду з якими параметрами
//      викликано (для довідки та попередження про небезпечні команди).
// Граматики двох мов різні лише на рівні лексем, тому дерево і вирази — спільні.

/// Мова оболонки сесії: від неї залежать лексер і вигляд промпту.
enum ShellDialect: String, CaseIterable, Sendable {
    case powershell
    case zsh

    var title: String {
        switch self {
        case .powershell: return "PowerShell"
        case .zsh: return "zsh"
        }
    }

    /// «PS ~/Documents>» для PowerShell, «~/Documents %» для zsh — як у Terminal.app.
    func prompt(_ directory: String) -> String {
        switch self {
        case .powershell: return "PS \(directory)>"
        case .zsh: return "\(directory) %"
        }
    }

    /// Лексер мови (термінальні символи граматики).
    var lexer: any ShellLexer {
        switch self {
        case .powershell: return PowerShellLexer()
        case .zsh: return ZshLexer()
        }
    }
}

/// Вид лексеми — термінального символу граматики.
enum LexemeKind: String, Sendable {
    case word          // слово: ім'я команди, шлях, аргумент
    case parameter     // -Path, -la, --color=auto
    case variable      // $name, ${x}, $env:PATH
    case assignment    // NAME=value (zsh)
    case string        // "…", '…'
    case number        // 42, 1.5, 10MB, 0x1F
    case `operator`    // -gt, =, &&, >, 2>&1, ,
    case keyword       // if, foreach, then, fi …
    case comment       // # …
    case typeLiteral   // [int], [System.IO.File]
    case pipe          // |
    case separator     // ; або новий рядок
    case groupOpen     // ( { $( @(
    case groupClose    // ) }
}

/// Лексема: вид, текст і місце в рядку (UTF-16, як у NSString і NSTextView).
struct Lexeme: Equatable {
    var kind: LexemeKind
    var text: String
    var range: NSRange
}

/// Лексер мови оболонки.
protocol ShellLexer {
    func tokenize(_ text: String) -> [Lexeme]
}

/// Посимвольний прохід по рядку для лексерів. Працює з `Character` (літера з діакритикою чи емодзі —
/// один символ), а діапазони рахує в UTF-16, щоб їх можна було одразу застосувати до тексту у вікні.
struct CharacterScanner {
    let characters: [Character]
    private let offsets: [Int]
    private(set) var index = 0

    init(_ text: String) {
        characters = Array(text)
        var offsets: [Int] = []
        offsets.reserveCapacity(characters.count + 1)
        var position = 0
        for character in characters {
            offsets.append(position)
            position += character.utf16.count
        }
        offsets.append(position)
        self.offsets = offsets
    }

    var isAtEnd: Bool { index >= characters.count }

    func peek(_ offset: Int = 0) -> Character? {
        let position = index + offset
        return position >= 0 && position < characters.count ? characters[position] : nil
    }

    mutating func advance(_ count: Int = 1) {
        index = min(index + count, characters.count)
    }

    /// Пропустити символи, поки виконується умова.
    mutating func skip(while predicate: (Character) -> Bool) {
        while let character = peek(), predicate(character) { index += 1 }
    }

    /// Лексема від `start` до поточної позиції.
    func lexeme(_ kind: LexemeKind, from start: Int) -> Lexeme {
        let range = NSRange(location: offsets[start], length: offsets[index] - offsets[start])
        return Lexeme(kind: kind, text: String(characters[start..<index]), range: range)
    }

    /// Перенаправлення виводу з поточної позиції: `>`, `>>`, `2>`, `2>&1`, `*>`, `<`, `<<`, `&>`.
    /// Повертає довжину або `nil`.
    func redirectLength() -> Int? {
        var length = 0
        if let first = peek(), first.isASCII, first.isNumber || first == "*" { length += 1 }
        if peek(length) == "&", peek(length + 1) == ">" { length += 1 }
        guard let arrow = peek(length), arrow == ">" || arrow == "<" else { return nil }
        length += 1
        while peek(length) == arrow, length < 4 { length += 1 }
        if peek(length) == "&", let target = peek(length + 1), target.isNumber || target == "-" { length += 2 }
        return length
    }

    /// Число: 42, 3.14, 0x1F, 10MB, 1.5GB (суфікси PowerShell лише коли `allowSizeSuffix`).
    static func isNumber(_ word: String, allowSizeSuffix: Bool) -> Bool {
        var text = word.lowercased()
        if text.hasPrefix("0x") {
            return text.count > 2 && text.dropFirst(2).allSatisfy(\.isHexDigit)
        }
        if allowSizeSuffix {
            for suffix in ["kb", "mb", "gb", "tb", "pb"] where text.hasSuffix(suffix) {
                text.removeLast(2)
                break
            }
        }
        guard let first = text.first, first.isASCII, first.isNumber, text.last != "." else { return false }
        var seenDot = false
        for character in text {
            if character == "." {
                if seenDot { return false }
                seenDot = true
            } else if !(character.isASCII && character.isNumber) {
                return false
            }
        }
        return true
    }
}
