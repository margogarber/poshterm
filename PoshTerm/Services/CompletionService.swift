import Foundation

// Курсова — покращення 1: Tab-автодоповнення.
//
// Власний автокомпліт не пишемо: PowerShell уже вміє доповнювати командлети, параметри,
// шляхи, змінні й значення enum. Це робить вбудована функція `TabExpansion2`
// (обгортка над `CommandCompletion.CompleteInput`) — так само, як PSReadLine у звичайному pwsh.
// Окремий фоновий процес pwsh отримує рядок вводу і позицію курсора та повертає варіанти
// одним рядком JSON. Процес сесії не використовується, тож запити на доповнення
// не з'являються ні у виводі, ні в історії команд, і працюють навіть під час довгої команди.

/// Вид варіанта доповнення — для значка в меню (`CompletionResultType` з PowerShell).
enum CompletionKind: String, Sendable {
    case command = "Command"
    case parameterName = "ParameterName"
    case parameterValue = "ParameterValue"
    case providerItem = "ProviderItem"
    case providerContainer = "ProviderContainer"
    case variable = "Variable"
    case property = "Property"
    case method = "Method"
    case type = "Type"
    case keyword = "Keyword"
    case history = "History"
    case other = "Text"

    init(powerShell name: String) {
        self = CompletionKind(rawValue: name) ?? .other
    }

    /// SF Symbol для пункту меню.
    var symbol: String {
        switch self {
        case .command: return "terminal"
        case .parameterName: return "minus"
        case .parameterValue: return "list.bullet"
        case .providerItem: return "doc"
        case .providerContainer: return "folder"
        case .variable: return "dollarsign"
        case .property: return "p.circle"
        case .method: return "m.circle"
        case .type: return "t.square"
        case .keyword: return "k.circle"
        case .history: return "clock"
        case .other: return "text.cursor"
        }
    }
}

/// Один варіант доповнення.
struct CompletionItem: Equatable, Sendable {
    /// Що вставити в рядок вводу.
    var text: String
    /// Що показати в меню (для шляхів — лише ім'я файлу).
    var title: String
    var kind: CompletionKind
    /// Підказка: синтаксис командлета, тип параметра або повний шлях.
    var toolTip: String
}

/// Відповідь: які символи рядка замінити і на що.
struct CompletionResult: Equatable, Sendable {
    /// Діапазон у рядку вводу (UTF-16, як у NSString і в рядках .NET).
    var replacement: NSRange
    var items: [CompletionItem]

    /// Спільний початок усіх варіантів — його можна вставити одразу, ще до вибору в меню.
    var commonPrefix: String {
        guard var prefix = items.first?.text else { return "" }
        for item in items.dropFirst() {
            while !item.text.lowercased().hasPrefix(prefix.lowercased()) { prefix.removeLast() }
            if prefix.isEmpty { break }
        }
        return prefix
    }

    /// Новий текст рядка вводу після вставки `text` замість діапазону `replacement`.
    func applying(_ text: String, to input: String) -> (text: String, cursor: Int) {
        let source = input as NSString
        let range = NSIntersectionRange(replacement, NSRange(location: 0, length: source.length))
        let result = source.replacingCharacters(in: range, with: text)
        return (result, range.location + (text as NSString).length)
    }
}

/// Хто вміє доповнювати рядок вводу. Протокол — щоб у тестах і демо обходитися без pwsh.
@MainActor
protocol CompletionProvider: AnyObject {
    /// Варіанти для `input` з курсором у позиції `cursor` (UTF-16); `directory` — поточна папка сесії.
    /// `nil` — доповнення недоступне (немає pwsh, таймаут, попередній запит ще виконується).
    func complete(_ input: String, cursor: Int, directory: String) async -> CompletionResult?
}

/// Доповнення через окремий фоновий процес pwsh і `TabExpansion2`.
@MainActor
final class PwshCompletionService: CompletionProvider {
    /// Більше варіантів у меню не показуємо: довгий список однаково ніхто не гортає.
    static let maxItems = 60
    static let timeout: Duration = .seconds(4)

    private let shellURL: URL?
    private var process: PwshProcess?
    private var generation = 0
    private var pendingMarker: String?
    private var collected: [String] = []
    private var continuation: CheckedContinuation<String?, Never>?

    init(shellURL: URL? = PwshProcess.locate()) {
        self.shellURL = shellURL
    }

    /// Запустити процес заздалегідь: перший запуск pwsh триває близько секунди,
    /// а користувач чекає меню одразу після Tab.
    func warmUp() {
        _ = ensureProcess()
    }

    func complete(_ input: String, cursor: Int, directory: String) async -> CompletionResult? {
        let json = await evaluate(timeout: Self.timeout) { marker in
            Self.script(input: input, cursor: cursor, directory: directory, marker: marker)
        }
        return json.flatMap(Self.parse)
    }

    /// Виконати скрипт у фоновому pwsh і повернути весь його stdout до маркера кінця.
    /// Тим самим процесом користуються доповнення (Tab) і таблиця об'єктів (:grid).
    /// `nil` — pwsh немає, попередній запит ще виконується або вийшов час.
    func evaluate(timeout: Duration, _ makeScript: (_ marker: String) -> String) async -> String? {
        guard continuation == nil, let process = ensureProcess() else { return nil }
        let marker = LocalShellBackend.newMarker()
        pendingMarker = marker
        collected = []
        let script = makeScript(marker)

        // pwsh «завис» (наприклад, на мережевій папці) — зупиняємо його; наступний запит запустить новий.
        let watchdog = Task { [weak self] in
            try? await Task.sleep(for: timeout)
            guard !Task.isCancelled, let self, self.pendingMarker == marker else { return }
            self.restart()
        }
        let output: String? = await withCheckedContinuation { continuation in
            self.continuation = continuation
            process.send(script)
        }
        watchdog.cancel()
        return output
    }

    // MARK: - Скрипт і розбір відповіді

    /// Рядок у PowerShell в одинарних лапках: усередині подвоюється лише сама лапка.
    static func quoted(_ text: String) -> String {
        "'" + text.replacingOccurrences(of: "'", with: "''") + "'"
    }

    /// Команда для фонового pwsh: перейти в папку сесії, викликати TabExpansion2,
    /// надрукувати результат одним рядком JSON, а потім маркер кінця.
    /// Кожна інструкція — в одному рядку, а в кінці порожній рядок: у режимі `-Command -`
    /// pwsh виконує багаторядковий блок лише після порожнього рядка.
    static func script(input: String, cursor: Int, directory: String, marker: String) -> String {
        let completion = "$__pt = TabExpansion2 -inputScript \(quoted(input)) -cursorColumn \(cursor); "
            + "[ordered]@{ index = $__pt.ReplacementIndex; length = $__pt.ReplacementLength; "
            + "items = @($__pt.CompletionMatches | Select-Object -First \(maxItems) | ForEach-Object { "
            + "[ordered]@{ text = $_.CompletionText; title = $_.ListItemText; kind = $_.ResultType.ToString(); tip = $_.ToolTip } }) } "
            + "| ConvertTo-Json -Compress -Depth 4"
        return [
            "Set-Location -LiteralPath \(quoted(directory)) -ErrorAction SilentlyContinue",
            "try { \(completion) } catch { '{\"index\":0,\"length\":0,\"items\":[]}' }",
            "'\(marker)'",
            "",
            "",
        ].joined(separator: "\n")
    }

    private struct Payload: Decodable {
        struct Item: Decodable {
            var text: String
            var title: String?
            var kind: String?
            var tip: String?
        }
        var index: Int
        var length: Int
        var items: [Item]
    }

    /// JSON від pwsh → `CompletionResult`. Невалідна відповідь — `nil`.
    static func parse(_ json: String) -> CompletionResult? {
        guard let payload = try? JSONDecoder().decode(Payload.self, from: Data(json.utf8)) else { return nil }
        let items = payload.items.map { item in
            let tip = (item.tip ?? "").trimmingCharacters(in: .whitespacesAndNewlines)
            return CompletionItem(text: item.text,
                                  title: item.title ?? item.text,
                                  kind: CompletionKind(powerShell: item.kind ?? ""),
                                  toolTip: tip == item.text ? "" : tip)
        }
        return CompletionResult(replacement: NSRange(location: max(payload.index, 0), length: max(payload.length, 0)),
                                items: items)
    }

    // MARK: - Процес

    private func ensureProcess() -> PwshProcess? {
        if let process, process.isRunning { return process }
        guard let shellURL else { return nil }
        generation += 1
        let current = generation
        let process = PwshProcess(executableURL: shellURL)
        let lineHandler: @MainActor @Sendable (String, OutputStreamKind) -> Void = { [weak self] line, stream in
            guard let self, self.generation == current, stream == .stdout else { return }
            self.receive(line)
        }
        let exitHandler: @MainActor @Sendable (Int32) -> Void = { [weak self] _ in
            guard let self, self.generation == current else { return }
            self.process = nil
            self.finish(nil)
        }
        process.onLine = { line, stream in
            DispatchQueue.main.async { MainActor.assumeIsolated { lineHandler(line, stream) } }
        }
        process.onExit = { status in
            DispatchQueue.main.async { MainActor.assumeIsolated { exitHandler(status) } }
        }
        do {
            try process.start(in: FileManager.default.homeDirectoryForCurrentUser)
        } catch {
            return nil
        }
        self.process = process
        return process
    }

    private func receive(_ line: String) {
        guard let marker = pendingMarker else { return }
        if line == marker {
            finish(collected.joined())
        } else {
            collected.append(line)
        }
    }

    private func finish(_ json: String?) {
        pendingMarker = nil
        collected = []
        let pending = continuation
        continuation = nil
        pending?.resume(returning: json)
    }

    private func restart() {
        generation += 1
        process?.terminate()
        process = nil
        finish(nil)
    }
}
