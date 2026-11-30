import Foundation

/// Уточнена абстракція 1: звичайна вкладка або половина split.
/// Кожна команда записується в БД (`history_entry`, ЛР2) — до виконання і з результатом.
@MainActor
final class InteractiveSession: TerminalSession {
    override func recordStart(_ command: String, source: CommandSource) -> Int64? {
        var entry = HistoryEntry(command: command, workingDirectory: workingDirectory, source: source)
        do {
            try history.save(&entry)
            return entry.id
        } catch {
            notice(L("Не вдалося зберегти команду в історію: %@", error.localizedDescription), isError: true)
            return nil
        }
    }

    override func recordFinish(id: Int64, exitCode: Int, durationMs: Int) {
        do {
            try history.finish(id: id, exitCode: exitCode, durationMs: durationMs)
        } catch {
            write(L("Не вдалося оновити історію: %@", error.localizedDescription), isError: true)
        }
    }

    /// З БД, новіші першими, без підряд однакових — спільна історія всіх вкладок.
    override func recentCommands(limit: Int = 200) -> [String] {
        Self.collapsingRepeats(((try? history.recent(limit: limit)) ?? []).map(\.command))
    }
}

/// Уточнена абстракція 2: приватна вкладка (⇧⌘N), як «інкогніто» в браузері.
/// Команди не потрапляють у БД (зручно, коли в команді токен чи пароль) —
/// ↑↓ працюють лише в межах цієї вкладки і забуваються після її закриття.
@MainActor
final class PrivateSession: TerminalSession {
    private var commands: [String] = []

    override var isPrivate: Bool { true }

    override var greeting: String? {
        L("Приватна сесія: команди не записуються в історію і зникнуть після закриття вкладки.")
    }

    override func recordStart(_ command: String, source: CommandSource) -> Int64? {
        commands.append(command)
        return nil
    }

    override func recentCommands(limit: Int = 200) -> [String] {
        Array(Self.collapsingRepeats(commands.reversed()).prefix(limit))
    }
}
