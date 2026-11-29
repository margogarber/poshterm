-- PoshTerm — структура бази даних (SQLite)
-- Файл БД: ~/Library/Application Support/PoshTerm/poshterm.sqlite
-- Ця ж схема виконується міграцією "v1_initial_schema" в AppDatabase.swift

PRAGMA foreign_keys = ON;

-- Профіль оформлення терміналу: шрифт, фон, розмір вікна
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

-- Колір одного типу синтаксичної конструкції в межах профілю
CREATE TABLE token_color (
    id          INTEGER PRIMARY KEY AUTOINCREMENT,
    profile_id  INTEGER NOT NULL REFERENCES profile(id) ON DELETE CASCADE,
    token_kind  TEXT    NOT NULL CHECK (token_kind IN
                ('cmdlet','parameter','string','variable','number','comment','operator','keyword')),
    hex         TEXT    NOT NULL,
    is_bold     INTEGER NOT NULL DEFAULT 0 CHECK (is_bold IN (0, 1)),
    UNIQUE (profile_id, token_kind)
);

-- Історія виконаних команд (спільна для всіх вкладок)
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

-- Картка довідки до команди для панелі довідки
CREATE TABLE help_card (
    id            INTEGER PRIMARY KEY AUTOINCREMENT,
    command_name  TEXT NOT NULL UNIQUE COLLATE NOCASE,
    summary_uk    TEXT NOT NULL,
    examples      TEXT NOT NULL DEFAULT '[]'   -- JSON-масив рядків
);
