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

## Репозиторій
https://github.com/margogarber/poshterm

## Структура
- `PoshTerm/Data` — моделі, міграції SQLite (GRDB) і репозиторії (шаблон Repository) — ЛР2;
- `PoshTermTests` — unit-тести репозиторіїв на БД у пам'яті;
- `docs/db` — схема БД `schema.sql`; `docs/uml` — UML-діаграми.
