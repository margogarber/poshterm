import Foundation

/// Лексер zsh — оболонки macOS за замовчуванням (Terminal.app).
/// Граматика команд та сама, що й у PowerShell (`SyntaxParser`), відрізняються лише лексеми:
/// параметри `-la` / `--color=auto`, змінні `$HOME`, присвоєння `NAME=value`, `&&`, `then … fi`.
struct ZshLexer: ShellLexer {
    static let keywords: Set<String> = [
        "if", "then", "else", "elif", "fi", "case", "esac", "for", "select", "while", "until", "do", "done",
        "in", "function", "time", "repeat", "coproc", "!", "[[", "]]", "noglob", "nocorrect",
    ]

    /// На цих символах закінчується слово. `{` `}` сюди не входять: `file{,.bak}` — одне слово.
    static let delimiters: Set<Character> = ["|", ";", "&", "(", ")", "\"", "'", "`", "<", ">"]

    /// Спеціальні змінні з одного символу: $? $# $@ $* $$ $! $- $0…$9
    static let specialVariables: Set<Character> = ["?", "#", "@", "*", "$", "!", "-"]

    func tokenize(_ text: String) -> [Lexeme] {
        var scanner = CharacterScanner(text)
        var result: [Lexeme] = []

        while let character = scanner.peek() {
            let start = scanner.index
            if character.isNewline {
                scanner.advance()
                result.append(scanner.lexeme(.separator, from: start))
                continue
            }
            if character.isWhitespace {
                scanner.skip { $0.isWhitespace && !$0.isNewline }
                continue
            }

            switch character {
            case "#":
                scanner.skip { !$0.isNewline }
                result.append(scanner.lexeme(.comment, from: start))

            case "\"":
                scanner.advance()
                Self.readQuoted(&scanner, closing: "\"", escapes: true)
                result.append(scanner.lexeme(.string, from: start))

            case "'":
                scanner.advance()
                Self.readQuoted(&scanner, closing: "'", escapes: false)
                result.append(scanner.lexeme(.string, from: start))

            case "`":
                // Стара форма підстановки команди `…` — малюємо як рядок.
                scanner.advance()
                Self.readQuoted(&scanner, closing: "`", escapes: true)
                result.append(scanner.lexeme(.string, from: start))

            case "$":
                if scanner.peek(1) == "'" {
                    scanner.advance(2)                                  // $'…' з \n, \t
                    Self.readQuoted(&scanner, closing: "'", escapes: true)
                    result.append(scanner.lexeme(.string, from: start))
                } else if scanner.peek(1) == "(" {
                    scanner.advance(2)                                  // $( … ) і $(( … ))
                    result.append(scanner.lexeme(.groupOpen, from: start))
                } else if scanner.peek(1) == "{" {
                    scanner.advance(2)
                    scanner.skip { $0 != "}" }
                    scanner.advance()
                    result.append(scanner.lexeme(.variable, from: start))
                } else if let next = scanner.peek(1), Self.specialVariables.contains(next) || (next.isASCII && next.isNumber) {
                    scanner.advance(2)
                    result.append(scanner.lexeme(.variable, from: start))
                } else {
                    scanner.advance()
                    scanner.skip { $0.isLetter || $0.isNumber || $0 == "_" }
                    result.append(scanner.lexeme(.variable, from: start))
                }

            case "(", "{":
                scanner.advance()
                result.append(scanner.lexeme(.groupOpen, from: start))

            case ")", "}":
                scanner.advance()
                result.append(scanner.lexeme(.groupClose, from: start))

            case "|":
                if scanner.peek(1) == "|" {
                    scanner.advance(2)
                    result.append(scanner.lexeme(.operator, from: start))
                } else {
                    scanner.advance(scanner.peek(1) == "&" ? 2 : 1)     // |& — разом зі stderr
                    result.append(scanner.lexeme(.pipe, from: start))
                }

            case "&" where scanner.peek(1) != ">":
                if scanner.peek(1) == "&" {
                    scanner.advance(2)
                    result.append(scanner.lexeme(.operator, from: start))
                } else {
                    scanner.advance()                                   // команда у фоні — кінець команди
                    result.append(scanner.lexeme(.separator, from: start))
                }

            case ";":
                scanner.advance(scanner.peek(1) == ";" ? 2 : 1)
                result.append(scanner.lexeme(.separator, from: start))

            default:
                if let length = scanner.redirectLength() {
                    scanner.advance(length)
                    result.append(scanner.lexeme(.operator, from: start))
                } else {
                    while let next = scanner.peek(), !next.isWhitespace, !Self.delimiters.contains(next) {
                        scanner.advance(next == "\\" ? 2 : 1)           // \  — екранований пробіл у шляху
                    }
                    if scanner.index == start { scanner.advance() }
                    let word = scanner.lexeme(.word, from: start)
                    result.append(Lexeme(kind: Self.classify(word.text), text: word.text, range: word.range))
                }
            }
        }
        return result
    }

    private static func readQuoted(_ scanner: inout CharacterScanner, closing: Character, escapes: Bool) {
        while let next = scanner.peek() {
            if escapes, next == "\\" { scanner.advance(2); continue }
            scanner.advance()
            if next == closing { break }
        }
    }

    static func classify(_ word: String) -> LexemeKind {
        if keywords.contains(word) { return .keyword }
        if word.count > 1, word.hasPrefix("-") {
            return CharacterScanner.isNumber(String(word.dropFirst()), allowSizeSuffix: false) ? .number : .parameter
        }
        if CharacterScanner.isNumber(word, allowSizeSuffix: false) { return .number }
        if isAssignment(word) { return .assignment }
        return .word
    }

    /// NAME=value, NAME+=value, arr[1]=x
    static func isAssignment(_ word: String) -> Bool {
        guard let equals = word.firstIndex(of: "="), equals != word.startIndex else { return false }
        var name = word[..<equals]
        if name.hasSuffix("+") { name = name.dropLast() }
        if let bracket = name.firstIndex(of: "[") { name = name[..<bracket] }
        guard let first = name.first, first.isLetter || first == "_" else { return false }
        return name.allSatisfy { $0.isLetter || $0.isNumber || $0 == "_" }
    }
}
