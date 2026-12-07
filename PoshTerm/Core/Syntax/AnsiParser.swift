import AppKit

// Курсова — кольори з утиліт (git, ls -G, brew).
//
// Програми фарбують вивід escape-послідовностями ANSI: «ESC[31m» — червоний, «ESC[0m» — скинути.
// Без розбору вони або видні як сміття «[31m», або (як було з NO_COLOR) кольору немає взагалі.
// AnsiParser — ще один маленький інтерпретатор (ЛР8): граматика послідовностей SGR
// (Select Graphic Rendition) перетворюється на чистий текст плюс ділянки з кольором.
// Інші керівні послідовності (курсор, очищення рядка, заголовок вікна OSC) просто відкидаються.

/// Колір ANSI: 16 базових, 256 індексованих або 24-бітний.
enum AnsiColor: Equatable, Sendable {
    case basic(Int)          // 0…15 (8…15 — «яскраві»)
    case indexed(Int)        // 16…255
    case rgb(Int, Int, Int)

    /// Базові кольори беремо з системної палітри й теми, щоб текст лишався читабельним і на світлому фоні.
    func color(in palette: SyntaxPalette) -> NSColor {
        switch self {
        case .basic(let index):
            let isLight = (palette.background.usingColorSpace(.sRGB)?.brightnessComponent ?? 0) > 0.6
            switch index % 8 {
            case 0: return palette.dimmed
            case 1: return .systemRed
            case 2: return .systemGreen
            case 3: return isLight ? .systemBrown : .systemYellow
            case 4: return .systemBlue
            case 5: return .systemPurple
            case 6: return .systemTeal
            default: return palette.foreground
            }
        case .indexed(let index):
            if index < 16 { return AnsiColor.basic(index).color(in: palette) }
            if index >= 232 {
                let level = CGFloat(8 + 10 * (index - 232)) / 255
                return NSColor(srgbRed: level, green: level, blue: level, alpha: 1)
            }
            let steps: [CGFloat] = [0, 95, 135, 175, 215, 255]
            let value = index - 16
            return NSColor(srgbRed: steps[value / 36] / 255, green: steps[(value / 6) % 6] / 255,
                           blue: steps[value % 6] / 255, alpha: 1)
        case .rgb(let red, let green, let blue):
            return NSColor(srgbRed: CGFloat(red) / 255, green: CGFloat(green) / 255, blue: CGFloat(blue) / 255, alpha: 1)
        }
    }
}

/// Ділянка рядка з кольором або жирністю (індекси UTF-16, як у NSString).
struct AnsiSpan: Equatable, Sendable {
    var location: Int
    var length: Int
    var color: AnsiColor?
    var isBold: Bool

    var range: NSRange { NSRange(location: location, length: length) }
}

enum AnsiParser {
    /// Розбирає один рядок виводу: чистий текст і ділянки зі стилем.
    static func parse(_ raw: String) -> (text: String, spans: [AnsiSpan]) {
        // «\r» без «\n» — програма перемальовує рядок (індикатор прогресу): лишаємо останній варіант.
        var line = raw
        if let carriage = line.lastIndex(of: "\r") { line = String(line[line.index(after: carriage)...]) }
        guard line.contains("\u{1B}") else { return (line, []) }

        var text = ""
        var spans: [AnsiSpan] = []
        var length = 0
        var color: AnsiColor?
        var bold = false
        let scalars = Array(line.unicodeScalars)
        var i = 0

        func emit(_ scalar: Unicode.Scalar) {
            text.unicodeScalars.append(scalar)
            let width = String(scalar).utf16.count
            if color != nil || bold {
                if let last = spans.last, last.color == color, last.isBold == bold,
                   last.location + last.length == length {
                    spans[spans.count - 1].length += width
                } else {
                    spans.append(AnsiSpan(location: length, length: width, color: color, isBold: bold))
                }
            }
            length += width
        }

        while i < scalars.count {
            let scalar = scalars[i]
            guard scalar == "\u{1B}" else {
                if scalar.value >= 0x20 || scalar == "\t" { emit(scalar) }   // інші керівні символи відкидаємо
                i += 1
                continue
            }
            let next = i + 1 < scalars.count ? scalars[i + 1] : nil
            if next == "[" {
                // CSI: параметри до кінцевого символу 0x40…0x7E.
                var j = i + 2
                var parameters = ""
                while j < scalars.count, !(0x40...0x7E).contains(scalars[j].value) {
                    parameters.unicodeScalars.append(scalars[j])
                    j += 1
                }
                if j < scalars.count, scalars[j] == "m" {
                    applySGR(parameters, color: &color, bold: &bold)
                }
                i = j + 1
            } else if next == "]" {
                // OSC (заголовок вікна, посилання): до BEL або ESC \.
                var j = i + 2
                while j < scalars.count, scalars[j] != "\u{07}", !(scalars[j] == "\u{1B}") { j += 1 }
                i = j < scalars.count && scalars[j] == "\u{1B}" ? j + 2 : j + 1
            } else {
                i += 2
            }
        }
        return (text, spans)
    }

    /// SGR: 0 — скинути, 1 — жирний, 22 — не жирний, 30–37/90–97 — колір, 39 — колір за замовчуванням,
    /// 38;5;N — 256 кольорів, 38;2;R;G;B — 24-бітний. Фон (40–49, 100–107, 48;…) не використовуємо.
    static func applySGR(_ parameters: String, color: inout AnsiColor?, bold: inout Bool) {
        let codes = parameters.isEmpty ? [0] : parameters.split(separator: ";", omittingEmptySubsequences: false)
            .map { Int($0) ?? 0 }
        var k = 0
        while k < codes.count {
            let code = codes[k]
            switch code {
            case 0: color = nil; bold = false
            case 1: bold = true
            case 22: bold = false
            case 30...37: color = .basic(code - 30)
            case 90...97: color = .basic(code - 90 + 8)
            case 39: color = nil
            case 38, 48:
                if k + 2 < codes.count, codes[k + 1] == 5 {
                    if code == 38 { color = .indexed(codes[k + 2]) }
                    k += 2
                } else if k + 4 < codes.count, codes[k + 1] == 2 {
                    if code == 38 { color = .rgb(codes[k + 2], codes[k + 3], codes[k + 4]) }
                    k += 4
                }
            default: break
            }
            k += 1
        }
    }
}
