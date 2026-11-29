# PoshTerm — PowerShell terminal for macOS

Нативний термінал для PowerShell 7 (pwsh) на macOS: Swift 6 + SwiftUI.

Курсовий проєкт з дисципліни «Технології розроблення програмного забезпечення»,
тема №8 «PowerShell terminal» (strategy, command, abstract factory, bridge,
interpreter, client-server).

Виконала: Гарбєр М.О., гр. ІА-з41.

## Можливості (план)
- вигляд типового терміналу, налаштування кольорів синтаксису, розміру й фону вікна;
- виконання команд PowerShell і запуск виконуваних файлів;
- кілька терміналів: вкладки та розділення вікна (split);
- локальний AI-помічник (Ollama) і панель довідки до команд.

## Запуск (v0.3)
1. `brew install --cask powershell` — PowerShell 7 (`pwsh`).
2. Відкрити `PoshTerm.xcodeproj` у Xcode 16+ і натиснути ⌘R.
3. ⌘N — нове вікно (окрема сесія), ⌘, — налаштування, ⌘Y — історія, ⌘K — очистити, ⌃C — зупинити.

Інтерактивні програми (vim, top) у цьому режимі не працюють — це свідоме обмеження.

## Репозиторій
https://github.com/margogarber/poshterm

## Структура
- `PoshTerm/Data` — моделі, міграції SQLite (GRDB) і репозиторії (шаблон Repository) — ЛР2;
- `PoshTerm/Services` — `PwshProcess`: дочірній процес pwsh через Process + Pipe — ЛР3;
- `PoshTerm/Core` — сесія терміналу (`TerminalSession`), тема (`ThemeStore`), підсвічування — ЛР3;
- `PoshTerm/UI` — вікно терміналу, налаштування (⌘,), історія команд (⌘Y) — ЛР3;
- `PoshTermTests` — unit-тести репозиторіїв, підсвічування і сесії pwsh;
- `docs/db` — схема БД `schema.sql`; `docs/uml` — UML-діаграми.
