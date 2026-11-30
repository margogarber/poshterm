# PoshTerm — PowerShell terminal for macOS

Нативний термінал для PowerShell 7 (pwsh) і zsh на macOS: Swift 6 + SwiftUI.

Курсовий проєкт з дисципліни «Технології розроблення програмного забезпечення»,
тема №8 «PowerShell terminal» (strategy, command, abstract factory, bridge,
interpreter, client-server).

Виконала: Гарбєр М.О., гр. ІА-з41.

## Можливості (план)
- вигляд типового терміналу, налаштування кольорів синтаксису, розміру й фону вікна;
- виконання команд PowerShell і запуск виконуваних файлів;
- кілька терміналів: вкладки та розділення вікна (split);
- локальний AI-помічник (Ollama) і панель довідки до команд.

## Запуск (v0.9)
1. `brew install --cask powershell` — PowerShell 7 (`pwsh`).
2. Для AI-помічника (необов'язково): `brew install ollama && brew services start ollama && ollama pull qwen2.5-coder:7b`.
3. Відкрити `PoshTerm.xcodeproj` у Xcode 16+ і натиснути ⌘R.
4. ⌘T — нова вкладка, ⌘D — розділити вікно, ⇧⌘W — закрити панель, ⌘] — інша панель, ⇧⌘P — палітра команд,
   ⌥⌘Z — скасувати дію, ⌘R — повторити останню команду, ⌘Y — історія, ⌘K — очистити, ⌃C — зупинити, ⌘, — налаштування,
   ⌃⌘1 / ⌃⌘2 / ⌃⌘3 — тема Dark / Light / Solarized, ⇧⌘N — приватна вкладка,
   ⌃⌥1 / ⌃⌥2 / ⌃⌥3 / ⌃⌥4 — бекенд сесії: локальний pwsh / пісочниця / демо / zsh,
   ⌃⌘T — нова вкладка zsh (звичайний термінал macOS),
   ⌃⌥5 / ⌃⌥6 — сесія на сервері poshterm-server (PowerShell / zsh), ⌃⌥S — сесії сервера.
5. Сервер сесій (ЛР9): `cd poshterm-server && swift run poshterm-server` (слухає 127.0.0.1:7878).

## Як виконується рядок (ЛР4, патерн Strategy)
Перемикач у панелі вікна: **Авто · PowerShell · Файл · AI**. У режимі «Авто» стратегію обирає сам рядок:
- `?? знайди всі pdf більше 10 МБ` — AI-помічник (Ollama) пропонує команду, вона з'являється в рядку вводу і виконується лише після Enter;
- `./build.sh --release`, `/usr/bin/whoami`, `~/Applications/X.app` — виконуваний файл окремим процесом;
- усе інше — команда в постійній сесії PowerShell.

## Дії терміналу як об'єкти (ЛР5, патерн Command)
Кожна дія — окремий клас з інтерфейсом `TerminalCommand` (`execute`, `undo`, `isEnabled`, гаряча клавіша).
Ті самі об'єкти використовують меню «Термінал», кнопки панелі, гарячі клавіші й палітра ⇧⌘P.
`CommandInvoker` веде журнал і стек скасування: закриту панель чи вкладку можна повернути з живою сесією pwsh.

## Теми оформлення (ЛР6, патерн Abstract Factory)
Тема — сімейство узгоджених об'єктів: кольори синтаксису (`SyntaxScheme`), фон (`BackgroundStyle`),
шрифт (`TerminalFont`) і курсор (`CursorStyle`). Їх створює одна фабрика `ThemeFactory`:
`DarkThemeFactory`, `LightThemeFactory`, `SolarizedThemeFactory` або `ProfileThemeFactory` (власні кольори з БД).
Готову тему можна обрати в налаштуваннях (вкладка «Теми»), у палітрі ⇧⌘P або гарячою клавішею; вона зберігається в профілі.

## Сесія і бекенд (ЛР7, патерн Bridge)
Дві незалежні ієрархії, з'єднані полем `TerminalSession.backend`:
- **абстракція** — як користувач працює з сесією: `InteractiveSession` (кожна команда в історії БД) або
  `PrivateSession` (приватна вкладка ⇧⌘N, історія лише в пам'яті);
- **реалізація** (`SessionBackend`) — де виконуються команди: `LocalPwshBackend` (pwsh на цьому Mac),
  `SandboxPwshBackend` (pwsh у тимчасовій папці з навчальними файлами, яка видаляється після закриття),
  `DemoBackend` (імітація кількох команд без PowerShell — для демонстрації і тестів); у ЛР9 додасться `RemoteServerBackend`.
Бекенд можна замінити просто під час роботи — значок ліворуч у рядку вводу, палітра ⇧⌘P або ⌃⌥1…3; вивід не губиться.
Якщо pwsh не встановлено, нові вкладки відкриваються з демо-бекендом.

## Підсвічування і вбудовані команди (ЛР8, патерн Interpreter)
Рядок команди розбирається в три кроки: лексер (`PowerShellLexer` або `ZshLexer`) → синтаксичне дерево
(`SyntaxParser`: Script → Pipeline → Command → Element / Group) → `interpret(_:)` у контексті `HighlightContext`.
Колір залежить від місця слова в граматиці: `ls` на початку команди — ім'я команди, після `Get-Help` — аргумент.
Те саме дерево підсвічує вивід, рядок вводу (поки друкуєте) і показує жовту плашку для `rm -rf`, `Remove-Item -Recurse`, `sudo`.

Міні-мова терміналу — другий інтерпретатор (`DirectiveParser` + вирази `ThemeDirective`, `SplitDirective`…):
`:theme dark|light|solarized`, `:font 14`, `:size 120x40`, `:split`, `:tab zsh`, `:shell pwsh|zsh|sandbox|demo`,
`:lang en|uk`, `:help [команда]`, `:clear`; кілька через `;`: `:theme light; :font 16`.

Також у ЛР8: **zsh** (`LocalZshBackend`) — звичайна оболонка macOS як ще одна реалізація мосту ЛР7,
і **мова інтерфейсу** українська / English (налаштування → «Загальні», або `:lang en`) без перезапуску.

Інтерактивні програми (vim, top) у цьому режимі не працюють — це свідоме обмеження.

## Репозиторій
https://github.com/margogarber/poshterm

## Структура
- `PoshTerm/Data` — моделі, міграції SQLite (GRDB) і репозиторії (шаблон Repository) — ЛР2;
- `PoshTerm/Services` — `PwshProcess`: дочірній процес через Process + Pipe — ЛР3; `OllamaClient` — ЛР4;
- `PoshTerm/Core` — сесія терміналу (`TerminalSession`), тема (`ThemeStore`), підсвічування — ЛР3;
- `PoshTerm/Core/Execution` — стратегії виконання і контекст `CommandDispatcher` — ЛР4;
- `PoshTerm/Core/Commands` — команди терміналу, ініціатор `CommandInvoker`, клієнт `CommandCenter` — ЛР5;
- `PoshTerm/Core/Themes` — абстрактна фабрика тем і клієнт `SyntaxPalette` — ЛР6;
- `PoshTerm/Core/Sessions` — міст: сесії (`TerminalSession`, `InteractiveSession`, `PrivateSession`) і бекенди (`SessionBackend` + 4 реалізації, zsh — ЛР8) — ЛР7;
- `PoshTerm/Core/Syntax` — інтерпретатор: лексери PowerShell і zsh, дерево виразів, контекст, міні-мова `:команд` — ЛР8;
- `PoshTerm/App/Localization*.swift` — мова інтерфейсу (українська / English) — ЛР8;
- `PoshTerm/App/WorkspaceModel.swift` — вкладки і панелі (одержувач команд) — ЛР5;
- `PoshTerm/UI` — вікно терміналу, налаштування (⌘,), історія команд (⌘Y) — ЛР3;
- `PoshTermTests` — unit-тести репозиторіїв, підсвічування, сесії pwsh, стратегій виконання, команд і фабрик тем;
- `docs/db` — схема БД `schema.sql`; `docs/uml` — UML-діаграми.

## Клієнт-сервер (ЛР9)
Три частини, як у посібнику:
- **PoshTermShared** — спільна частина (middleware): повідомлення `ClientMessage` / `ServerMessage` (Codable) і кадри TCP
  «4 байти довжини + JSON» (`MessageCodec`, `FrameDecoder`). Підключається і до застосунку, і до сервера.
- **poshterm-server** — консольний сервер (Network.framework, `NWListener` лише на 127.0.0.1): тримає сесії pwsh/zsh,
  пише кожну команду в SQLite (`poshterm-server.sqlite`), а сесія живе й після закриття вкладки.
- **PoshTerm.app** — клієнт: `RemoteServerBackend` — ще одна реалізація мосту ЛР7. Угорі вікна: перемикач
  **PowerShell | Термінал** і меню **Цей Mac / Сервер** зі списком сесій; `:shell server`, `:attach [id]`.

