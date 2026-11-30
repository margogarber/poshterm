import Foundation
import GRDB

/// Відкриває файл SQLite, виконує міграції і заповнює БД початковими даними.
/// Репозиторії отримують від нього `dbWriter` і більше нічого не знають про файл.
final class AppDatabase: Sendable {
    let dbWriter: any DatabaseWriter

    init(_ dbWriter: any DatabaseWriter) throws {
        self.dbWriter = dbWriter
        try migrator.migrate(dbWriter)
    }

    /// Робоча БД: ~/Library/Application Support/PoshTerm/poshterm.sqlite
    static func openDefault() throws -> AppDatabase {
        let folder = try FileManager.default
            .url(for: .applicationSupportDirectory, in: .userDomainMask, appropriateFor: nil, create: true)
            .appendingPathComponent("PoshTerm", isDirectory: true)
        try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)

        var config = Configuration()
        config.foreignKeysEnabled = true   // потрібно для ON DELETE CASCADE
        let queue = try DatabaseQueue(path: folder.appendingPathComponent("poshterm.sqlite").path,
                                      configuration: config)
        return try AppDatabase(queue)
    }

    /// БД у пам'яті — для unit-тестів і демо-режиму.
    static func inMemory() throws -> AppDatabase {
        try AppDatabase(DatabaseQueue())
    }

    // MARK: - Міграції

    private var migrator: DatabaseMigrator {
        var migrator = DatabaseMigrator()

        migrator.registerMigration("v1_initial_schema") { db in
            try db.execute(sql: Self.schemaSQL)
        }

        migrator.registerMigration("v1_seed") { db in
            try Self.seed(db)
        }

        // ЛР8: картки довідки для команд zsh (вкладка «Термінал macOS», :help ls).
        migrator.registerMigration("v2_zsh_help_cards") { db in
            for var card in Self.zshCards {
                try card.insert(db)
            }
        }

        return migrator
    }

    /// Та сама схема, що й у docs/db/schema.sql.
    static let schemaSQL = """
        CREATE TABLE profile (
            id              INTEGER PRIMARY KEY AUTOINCREMENT,
            name            TEXT    NOT NULL UNIQUE,
            font_name       TEXT    NOT NULL DEFAULT 'SF Mono',
            font_size       REAL    NOT NULL DEFAULT 13 CHECK (font_size BETWEEN 8 AND 48),
            background_hex  TEXT    NOT NULL DEFAULT '#1E1E1E',
            opacity         REAL    NOT NULL DEFAULT 1.0 CHECK (opacity BETWEEN 0.3 AND 1.0),
            columns         INTEGER NOT NULL DEFAULT 120 CHECK (columns BETWEEN 40 AND 400),
            rows            INTEGER NOT NULL DEFAULT 32  CHECK (rows BETWEEN 10 AND 200),
            is_default      INTEGER NOT NULL DEFAULT 0   CHECK (is_default IN (0, 1))
        );
        CREATE TABLE token_color (
            id          INTEGER PRIMARY KEY AUTOINCREMENT,
            profile_id  INTEGER NOT NULL REFERENCES profile(id) ON DELETE CASCADE,
            token_kind  TEXT    NOT NULL CHECK (token_kind IN
                        ('cmdlet','parameter','string','variable','number','comment','operator','keyword')),
            hex         TEXT    NOT NULL,
            is_bold     INTEGER NOT NULL DEFAULT 0 CHECK (is_bold IN (0, 1)),
            UNIQUE (profile_id, token_kind)
        );
        CREATE TABLE history_entry (
            id                 INTEGER PRIMARY KEY AUTOINCREMENT,
            command            TEXT    NOT NULL,
            working_directory  TEXT    NOT NULL,
            exit_code          INTEGER,
            started_at         TEXT    NOT NULL,
            duration_ms        INTEGER,
            source             TEXT    NOT NULL DEFAULT 'typed' CHECK (source IN ('typed','ai','history'))
        );
        CREATE INDEX history_entry_started_at ON history_entry(started_at);
        CREATE TABLE help_card (
            id            INTEGER PRIMARY KEY AUTOINCREMENT,
            command_name  TEXT NOT NULL UNIQUE COLLATE NOCASE,
            summary_uk    TEXT NOT NULL,
            examples      TEXT NOT NULL DEFAULT '[]'
        );
        """

    // MARK: - Початкові дані

    /// Профіль «Dark» за замовчуванням і кілька карток довідки для новачків.
    static let zshCards = [
        HelpCard(commandName: "ls",
                 summaryUk: "Показує вміст папки (zsh). -l — докладно, -a — разом з прихованими файлами.",
                 examples: ["ls", "ls -la ~/Documents", "ls *.pdf"]),
        HelpCard(commandName: "cd",
                 summaryUk: "Переходить в іншу папку. cd без аргументів — домашня папка, cd - — попередня.",
                 examples: ["cd ~/Desktop", "cd ..", "cd -"]),
        HelpCard(commandName: "rm",
                 summaryUk: "Видаляє файли без кошика. -r — папки з умістом, -f — без запитань. Обережно!",
                 examples: ["rm old.txt", "rm -i *.log", "rm -r build"]),
        HelpCard(commandName: "grep",
                 summaryUk: "Шукає рядки з текстом у файлах або у виводі іншої команди.",
                 examples: ["grep -i todo notes.txt", "ls | grep pdf", "grep -rn \"TODO\" ."]),
        HelpCard(commandName: "find",
                 summaryUk: "Шукає файли за іменем, розміром чи датою в усіх вкладених папках.",
                 examples: ["find . -name \"*.pdf\"", "find ~/Downloads -size +100M"]),
    ]

    private static func seed(_ db: Database) throws {
        var dark = Profile(name: "Dark", isDefault: true)
        try dark.insert(db)

        let palette: [(TokenKind, String, Bool)] = [
            (.cmdlet,    "#4FC1FF", true),
            (.parameter, "#9CDCFE", false),
            (.string,    "#CE9178", false),
            (.variable,  "#4EC9B0", false),
            (.number,    "#B5CEA8", false),
            (.comment,   "#6A9955", false),
            (.operator,  "#D4D4D4", false),
            (.keyword,   "#C586C0", true),
        ]
        for (kind, hex, bold) in palette {
            var color = TokenColor(profileId: dark.id!, tokenKind: kind, hex: hex, isBold: bold)
            try color.insert(db)
        }

        let cards = [
            HelpCard(commandName: "Get-ChildItem",
                     summaryUk: "Показує файли й папки в поточній або вказаній папці (аналог ls).",
                     examples: ["Get-ChildItem", "Get-ChildItem -Recurse -Filter *.pdf",
                                "Get-ChildItem | Where-Object Length -gt 10MB"]),
            HelpCard(commandName: "Set-Location",
                     summaryUk: "Переходить в іншу папку (аналог cd).",
                     examples: ["Set-Location ~/Documents", "Set-Location .."]),
            HelpCard(commandName: "Remove-Item",
                     summaryUk: "Видаляє файли або папки. Без кошика — безповоротно!",
                     examples: ["Remove-Item ./old.txt", "Remove-Item ./build -Recurse -WhatIf"]),
            HelpCard(commandName: "Get-Help",
                     summaryUk: "Показує довідку до будь-якої команди PowerShell.",
                     examples: ["Get-Help Get-ChildItem -Examples"]),
        ]
        for var card in cards {
            try card.insert(db)
        }
    }
}
