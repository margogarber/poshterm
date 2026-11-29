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

## Запуск (v0.4)
1. `brew install --cask powershell` — PowerShell 7 (`pwsh`).
2. Для AI-помічника (необов'язково): `brew install ollama && brew services start ollama && ollama pull qwen2.5-coder:7b`.
3. Відкрити `PoshTerm.xcodeproj` у Xcode 16+ і натиснути ⌘R.
4. ⌘N — нове вікно (окрема сесія), ⌘, — налаштування, ⌘Y — історія, ⌘K — очистити, ⌃C — зупинити.

## Як виконується рядок (ЛР4, патерн Strategy)
Перемикач у панелі вікна: **Авто · PowerShell · Файл · AI**. У режимі «Авто» стратегію обирає сам рядок:
- `?? знайди всі pdf більше 10 МБ` — AI-помічник (Ollama) пропонує команду, вона з'являється в рядку вводу і виконується лише після Enter;
- `./build.sh --release`, `/usr/bin/whoami`, `~/Applications/X.app` — виконуваний файл окремим процесом;
- усе інше — команда в постійній сесії PowerShell.

Інтерактивні програми (vim, top) у цьому режимі не працюють — це свідоме обмеження.

## Репозиторій
https://github.com/margogarber/poshterm

## Структура
- `PoshTerm/Data` — моделі, міграції SQLite (GRDB) і репозиторії (шаблон Repository) — ЛР2;
- `PoshTerm/Services` — `PwshProcess`: дочірній процес через Process + Pipe — ЛР3; `OllamaClient` — ЛР4;
- `PoshTerm/Core` — сесія терміналу (`TerminalSession`), тема (`ThemeStore`), підсвічування — ЛР3;
- `PoshTerm/Core/Execution` — стратегії виконання і контекст `CommandDispatcher` — ЛР4;
- `PoshTerm/UI` — вікно терміналу, налаштування (⌘,), історія команд (⌘Y) — ЛР3;
- `PoshTermTests` — unit-тести репозиторіїв, підсвічування, сесії pwsh і стратегій виконання;
- `docs/db` — схема БД `schema.sql`; `docs/uml` — UML-діаграми.
