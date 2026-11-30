import Foundation

/// Лексер PowerShell 7: термінальні символи граматики для `SyntaxParser`.
///
/// Перевірити його можна справжнім токенайзером PowerShell:
/// `[System.Management.Automation.PSParser]::Tokenize('Get-ChildItem -Path . | Where Length -gt 1KB', [ref]$null)`.
struct PowerShellLexer: ShellLexer {
    static let keywords: Set<String> = [
        "if", "elseif", "else", "foreach", "for", "while", "do", "until", "switch", "function", "filter",
        "param", "return", "break", "continue", "try", "catch", "finally", "throw", "trap", "exit",
        "begin", "process", "end", "in",
    ]

    /// Оператори порівняння й логіки, що пишуться як параметр: -gt, -like, -and …
    static let wordOperators: Set<String> = {
        let base = ["eq", "ne", "gt", "ge", "lt", "le", "like", "notlike", "match", "notmatch",
                    "contains", "notcontains", "in", "notin", "replace", "split"]
        var result = Set(base)
        for name in base {
            result.insert("c" + name)   // чутливі до регістру: -ceq, -cmatch
            result.insert("i" + name)   // явно нечутливі: -ieq, -imatch
        }
        result.formUnion(["and", "or", "not", "xor", "join", "is", "isnot", "as",
                          "band", "bor", "bxor", "bnot", "shl", "shr", "f"])
        return result
    }()

    /// На цих символах закінчується «голе» слово (bareword).
    static let delimiters: Set<Character> = ["|", ";", "(", ")", "{", "}", "\"", "'", ",", "<", ">", "&"]

    /// Символи, з яких може починатися окремий оператор: `=`, `+=`, `*`, `!` …
    static let operatorStarts: Set<Character> = ["=", "+", "-", "*", "/", "%", "!"]

    static func isVariableCharacter(_ character: Character) -> Bool {
        character.isLetter || character.isNumber || character == "_" || character == ":"
            || character == "?" || character == "^"
    }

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
            case "<" where scanner.peek(1) == "#":
                // Блоковий коментар <# … #>
                scanner.advance(2)
                while !scanner.isAtEnd, !(scanner.peek() == "#" && scanner.peek(1) == ">") { scanner.advance() }
                scanner.advance(2)
                result.append(scanner.lexeme(.comment, from: start))

            case "#":
                scanner.skip { !$0.isNewline }
                result.append(scanner.lexeme(.comment, from: start))

            case "\"":
                // Рядок з підстановками; ` (backtick) екранує наступний символ, "" — лапку.
                scanner.advance()
                while let next = scanner.peek() {
                    if next == "`" { scanner.advance(2); continue }
                    scanner.advance()
                    if next == "\"" {
                        if scanner.peek() == "\"" { scanner.advance(); continue }
                        break
                    }
                }
                result.append(scanner.lexeme(.string, from: start))

            case "'":
                // Рядок без підстановок; '' усередині — апостроф.
                scanner.advance()
                while let next = scanner.peek() {
                    scanner.advance()
                    if next == "'" {
                        if scanner.peek() == "'" { scanner.advance(); continue }
                        break
                    }
                }
                result.append(scanner.lexeme(.string, from: start))

            case "$":
                if scanner.peek(1) == "(" {
                    scanner.advance(2)                                  // $( … ) — підвираз
                    result.append(scanner.lexeme(.groupOpen, from: start))
                } else if scanner.peek(1) == "{" {
                    scanner.advance(2)                                  // ${ім'я з пробілами}
                    scanner.skip { $0 != "}" }
                    scanner.advance()
                    result.append(scanner.lexeme(.variable, from: start))
                } else {
                    scanner.advance()
                    scanner.skip(while: Self.isVariableCharacter)
                    result.append(scanner.lexeme(.variable, from: start))
                }

            case "@" where scanner.peek(1) == "(" || scanner.peek(1) == "{":
                scanner.advance(2)                                      // @( … ) масив, @{ … } хеш-таблиця
                result.append(scanner.lexeme(.groupOpen, from: start))

            case "(", "{":
                scanner.advance()
                result.append(scanner.lexeme(.groupOpen, from: start))

            case ")", "}":
                scanner.advance()
                result.append(scanner.lexeme(.groupClose, from: start))

            case "[" where scanner.peek(1)?.isLetter == true:
                // Літерал типу: [int], [System.Management.Automation.PSParser]
                scanner.advance()
                scanner.skip { $0 != "]" && !$0.isNewline }
                scanner.advance()
                result.append(scanner.lexeme(.typeLiteral, from: start))

            case "|":
                let isOr = scanner.peek(1) == "|"
                scanner.advance(isOr ? 2 : 1)
                result.append(scanner.lexeme(isOr ? .operator : .pipe, from: start))

            case "&" where scanner.peek(1) != ">":
                // && — «і далі», & — оператор виклику / запуск у фоні
                scanner.advance(scanner.peek(1) == "&" ? 2 : 1)
                result.append(scanner.lexeme(.operator, from: start))

            case ";":
                scanner.advance()
                result.append(scanner.lexeme(.separator, from: start))

            case ",":
                scanner.advance()
                result.append(scanner.lexeme(.operator, from: start))

            default:
                if let length = scanner.redirectLength() {
                    scanner.advance(length)
                    result.append(scanner.lexeme(.operator, from: start))
                } else if Self.operatorStarts.contains(character), Self.isStandaloneOperator(scanner) {
                    scanner.advance()
                    if scanner.peek() == "=" { scanner.advance() }
                    result.append(scanner.lexeme(.operator, from: start))
                } else {
                    scanner.skip { !$0.isWhitespace && !Self.delimiters.contains($0) }
                    if scanner.index == start { scanner.advance() }     // одиночний символ-роздільник
                    let word = scanner.lexeme(.word, from: start)
                    result.append(Lexeme(kind: Self.classify(word.text), text: word.text, range: word.range))
                }
            }
        }
        return result
    }

    /// `=`, `+=`, `-`, `*` як окреме слово (а не початок `-Path` чи `*.pdf`).
    private static func isStandaloneOperator(_ scanner: CharacterScanner) -> Bool {
        guard let next = scanner.peek(1) else { return true }
        if next == "=" {
            guard let after = scanner.peek(2) else { return true }
            return after.isWhitespace
        }
        return next.isWhitespace
    }

    /// Вид «голого» слова: параметр, оператор, число, ключове слово або просто слово.
    static func classify(_ word: String) -> LexemeKind {
        let lower = word.lowercased()
        if word.count > 1, word.hasPrefix("-") {
            let name = String(lower.dropFirst())
            if let first = name.first, first.isLetter || first == "_" {
                let bare = name.split(separator: ":", maxSplits: 1).first.map(String.init) ?? name
                return wordOperators.contains(bare) ? .operator : .parameter
            }
            if CharacterScanner.isNumber(name, allowSizeSuffix: true) { return .number }
            return .operator
        }
        if CharacterScanner.isNumber(word, allowSizeSuffix: true) { return .number }
        if keywords.contains(lower) { return .keyword }
        return .word
    }
}
