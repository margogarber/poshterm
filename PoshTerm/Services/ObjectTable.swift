import Foundation

// Курсова — покращення: таблиця об'єктів замість Out-GridView.
//
// Out-GridView на macOS не працює (у PowerShell 7 він є лише у Windows). PoshTerm показує
// результат команди PowerShell як таблицю з сортуванням і фільтром: `:grid Get-Process`.
// Команда виконується у фоновому pwsh (тому ж, що й Tab-доповнення), а кожен об'єкт
// перетворюється на рядок таблиці з тими самими властивостями, які PowerShell показав би сам.

/// Результат команди у вигляді таблиці.
struct ObjectTable: Equatable, Identifiable {
    let id = UUID()
    var command: String
    var columns: [String]
    var rows: [[String]]
    /// Об'єктів більше за ліміт — показано лише перші.
    var isTruncated = false

    static func == (lhs: ObjectTable, rhs: ObjectTable) -> Bool {
        lhs.command == rhs.command && lhs.columns == rhs.columns && lhs.rows == rhs.rows
            && lhs.isTruncated == rhs.isTruncated
    }

    /// CSV для буфера обміну (Numbers і Excel вставляють його як таблицю).
    func csv(rows selected: [[String]]? = nil) -> String {
        func field(_ value: String) -> String {
            guard value.contains(where: { $0 == "," || $0 == "\"" || $0.isNewline }) else { return value }
            return "\"" + value.replacingOccurrences(of: "\"", with: "\"\"") + "\""
        }
        return ([columns] + (selected ?? rows)).map { $0.map(field).joined(separator: ",") }.joined(separator: "\n")
    }
}

/// Хто вміє виконати команду і повернути її об'єкти таблицею.
@MainActor
protocol ObjectTableProvider: AnyObject {
    func table(for command: String, directory: String) async -> Result<ObjectTable, DirectiveError>
}

extension PwshCompletionService: ObjectTableProvider {
    static let maxRows = 1000
    static let tableTimeout: Duration = .seconds(20)

    func table(for command: String, directory: String) async -> Result<ObjectTable, DirectiveError> {
        let json = await evaluate(timeout: Self.tableTimeout) { marker in
            Self.tableScript(command: command, directory: directory, marker: marker)
        }
        guard let json else {
            return .failure(DirectiveError(message: L("PowerShell не відповів (немає pwsh, зайнятий або минуло 20 с)")))
        }
        return Self.parseTable(json, command: command)
    }

    /// Колонки — властивості, які PowerShell показує за замовчуванням (DefaultDisplayPropertySet);
    /// для файлів — Mode, LastWriteTime, Length, Name, як у Get-ChildItem; інакше перші 10 властивостей.
    static func tableScript(command: String, directory: String, marker: String) -> String {
        let body = [
            "$__d = @(\(command)) | Select-Object -First \(maxRows + 1)",
            "$__more = $__d.Count -gt \(maxRows)",
            "$__d = @($__d | Select-Object -First \(maxRows))",
            "if ($__d.Count -eq 0) { '{\"columns\":[],\"rows\":[],\"more\":false}'; return }",
            "$__f = $__d[0]",
            "$__simple = $__f -is [string] -or $__f -is [ValueType]",
            "$__p = @($__f.PSStandardMembers.DefaultDisplayPropertySet.ReferencedPropertyNames | Where-Object { $_ })",
            "if ($__f -is [System.IO.FileSystemInfo]) { $__p = @('Mode', 'LastWriteTime', 'Length', 'Name') } "
                + "elseif ($__simple) { $__p = @('Value') } "
                + "elseif ($__p.Count -eq 0) { $__p = @($__f.PSObject.Properties | Select-Object -First 10 -ExpandProperty Name) }",
            "$__r = [System.Collections.Generic.List[object]]::new()",
            "foreach ($o in $__d) { if ($__simple) { $__r.Add(@(\"$o\")) } else { $__r.Add(@(foreach ($p in $__p) { \"$($o.$p)\" })) } }",
            "[ordered]@{ columns = $__p; rows = $__r; more = $__more } | ConvertTo-Json -Compress -Depth 4",
        ].joined(separator: "; ")
        return [
            "Set-Location -LiteralPath \(quoted(directory)) -ErrorAction SilentlyContinue",
            "& { try { \(body) } catch { [ordered]@{ error = $_.Exception.Message } | ConvertTo-Json -Compress } }",
            "'\(marker)'",
            "",
            "",
        ].joined(separator: "\n")
    }

    private struct TablePayload: Decodable {
        var columns: [String]?
        var rows: [[String]]?
        var more: Bool?
        var error: String?
    }

    static func parseTable(_ json: String, command: String) -> Result<ObjectTable, DirectiveError> {
        // Перед JSON можуть бути попередження команди — беремо останній рядок, що схожий на об'єкт.
        let line = json.split(separator: "\n").last { $0.hasPrefix("{") }.map(String.init) ?? json
        guard let payload = try? JSONDecoder().decode(TablePayload.self, from: Data(line.utf8)) else {
            return .failure(DirectiveError(message: L("Не вдалося прочитати результат команди")))
        }
        if let error = payload.error { return .failure(DirectiveError(message: error)) }
        let columns = payload.columns ?? []
        guard !columns.isEmpty else { return .failure(DirectiveError(message: L("Команда нічого не повернула"))) }
        return .success(ObjectTable(command: command, columns: columns, rows: payload.rows ?? [],
                                    isTruncated: payload.more ?? false))
    }
}

// MARK: - Курсова: синтаксис команди для панелі довідки

/// Синтаксис команди від самої оболонки (Get-Command -Syntax).
struct CommandSyntax: Equatable, Sendable {
    /// Повна назва (аліас `ls` → `Get-ChildItem`).
    var name: String
    var syntax: String
}

@MainActor
protocol CommandSyntaxProvider: AnyObject {
    func syntax(for command: String) async -> CommandSyntax?
}

extension PwshCompletionService: CommandSyntaxProvider {
    func syntax(for command: String) async -> CommandSyntax? {
        let json = await evaluate(timeout: Self.timeout) { marker in
            Self.syntaxScript(command: command, marker: marker)
        }
        return json.flatMap(Self.parseSyntax)
    }

    static func syntaxScript(command: String, marker: String) -> String {
        let body = [
            "$__c = Get-Command \(quoted(command)) -ErrorAction SilentlyContinue | Select-Object -First 1",
            // ResolvedCommand буває порожнім, поки модуль командлета не завантажено, тому — за Definition.
            "if ($__c -and $__c.CommandType -eq 'Alias') { $__c = Get-Command $__c.Definition -ErrorAction SilentlyContinue | Select-Object -First 1 }",
            "if (-not $__c) { '{\"missing\":1}'; return }",
            "[ordered]@{ name = $__c.Name; syntax = (Get-Command $__c.Name -Syntax | Out-String -Width 120).Trim() } | ConvertTo-Json -Compress",
        ].joined(separator: "; ")
        return ["& { try { \(body) } catch { [ordered]@{ error = $_.Exception.Message } | ConvertTo-Json -Compress } }",
                "'\(marker)'", "", ""].joined(separator: "\n")
    }

    private struct SyntaxPayload: Decodable {
        var name: String?
        var syntax: String?
    }

    static func parseSyntax(_ json: String) -> CommandSyntax? {
        guard let payload = try? JSONDecoder().decode(SyntaxPayload.self, from: Data(json.utf8)),
              let name = payload.name, !name.isEmpty else { return nil }
        return CommandSyntax(name: name, syntax: payload.syntax ?? "")
    }
}
