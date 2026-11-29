import AppKit

/// Спрощене підсвічування PowerShell регулярними виразами (етап лаби 3).
/// У лабі 8 його замінять лексер і дерево виразів (шаблон Interpreter).
///
/// Правила застосовуються по черзі, і пізніше правило перекриває попереднє:
/// так рядок у лапках «перемагає» командлет усередині нього, а коментар — усе інше.
enum SyntaxHighlighter {
    struct Span: Equatable {
        var range: NSRange
        var kind: TokenKind
    }

    private struct Rule {
        let kind: TokenKind
        let regex: NSRegularExpression
        let group: Int
    }

    nonisolated(unsafe) private static let rules: [Rule] = [
        // Verb-Noun: Get-ChildItem, Where-Object
        rule(.cmdlet, #"\b[A-Za-z]+-[A-Za-z][A-Za-z0-9]*\b"#),
        // перше слово команди: на початку рядка або після | ; { (  — аліаси, git, ./script.sh
        rule(.cmdlet, #"(?:^|[|;{(])\s*([A-Za-z_.~/][\w.~/-]*)"#, group: 1),
        rule(.keyword, #"(?<![\w-])(?:if|elseif|else|foreach|for|while|do|until|switch|function|filter|param|return|break|continue|try|catch|finally|throw|begin|process|end|in)(?![\w-])"#,
             caseInsensitive: true),
        rule(.number, #"(?<![\w$.-])\d+(?:\.\d+)?(?:KB|MB|GB|TB|PB)?(?![\w.])"#, caseInsensitive: true),
        rule(.parameter, #"(?<=\s)-[A-Za-z][\w]*"#),
        rule(.operator, #"\||(?<![\w-])-(?:eq|ne|gt|ge|lt|le|like|notlike|match|notmatch|contains|notcontains|in|notin|and|or|not|replace|split|join)(?![\w-])|(?<=\s)(?:=|\+|\*|/|%|>|>>|2>)(?=\s)"#,
             caseInsensitive: true),
        rule(.variable, #"\$(?:\{[^}]*\}|[\w:?^]+)"#),
        rule(.string, #""(?:[^"`]|`.)*"|'(?:[^']|'')*'"#),
        rule(.comment, #"#.*$"#),
    ]

    private static func rule(_ kind: TokenKind, _ pattern: String, group: Int = 0,
                             caseInsensitive: Bool = false) -> Rule {
        var options: NSRegularExpression.Options = [.anchorsMatchLines]
        if caseInsensitive { options.insert(.caseInsensitive) }
        // Шаблони сталі й перевірені тестами, тому try! тут безпечний.
        return Rule(kind: kind, regex: try! NSRegularExpression(pattern: pattern, options: options), group: group)
    }

    /// Неперетинні ділянки тексту з типом токена (індекси — UTF-16, як у NSString).
    static func spans(in text: String) -> [Span] {
        let length = (text as NSString).length
        guard length > 0 else { return [] }
        var kinds = [TokenKind?](repeating: nil, count: length)
        let whole = NSRange(location: 0, length: length)
        for rule in rules {
            for match in rule.regex.matches(in: text, range: whole) {
                let range = match.range(at: rule.group)
                guard range.location != NSNotFound, range.length > 0 else { continue }
                for index in range.location..<NSMaxRange(range) { kinds[index] = rule.kind }
            }
        }

        var spans: [Span] = []
        var start = 0
        while start < length {
            guard let kind = kinds[start] else { start += 1; continue }
            var end = start + 1
            while end < length, kinds[end] == kind { end += 1 }
            spans.append(Span(range: NSRange(location: start, length: end - start), kind: kind))
            start = end
        }
        return spans
    }

    static func highlight(_ text: String, palette: SyntaxPalette) -> NSMutableAttributedString {
        let result = NSMutableAttributedString(string: text, attributes: palette.attributes(for: nil))
        for span in spans(in: text) {
            result.addAttributes(palette.attributes(for: span.kind), range: span.range)
        }
        return result
    }
}
