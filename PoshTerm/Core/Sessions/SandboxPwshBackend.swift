import Foundation

/// Конкретна реалізація 2: справжній pwsh, але в тимчасовій «пісочниці».
///
/// Для новачків: перед стартом створюється окрема папка з кількома навчальними файлами,
/// `HOME` вказує на неї (тож `cd ~` не веде у ваші справжні папки), а після закриття
/// панелі або заміни бекенду папка видаляється. Можна спокійно спробувати
/// `Remove-Item -Recurse`, не ризикуючи своїми файлами.
///
/// Це навчальна підстраховка, а не захист: абсолютним шляхом (`cd /Users/...`)
/// pwsh усе одно дістанеться будь-якої папки, доступної користувачу.
@MainActor
final class SandboxPwshBackend: LocalPwshBackend {
    override var kind: BackendKind { .sandbox }
    override var detail: String { L("pwsh у пісочниці %@", folder?.path ?? root.path) }
    override var homeDirectory: String { folder?.path ?? root.path }

    /// Де створюються папки пісочниць (у тестах — тимчасова папка тесту).
    let root: URL
    private(set) var folder: URL?

    init(pwshURL: URL? = PwshProcess.locate(),
         root: URL = FileManager.default.temporaryDirectory.appendingPathComponent("PoshTerm-sandbox", isDirectory: true)) {
        self.root = root
        super.init(pwshURL: pwshURL)
    }

    /// Навчальні файли: щоб було що шукати, сортувати й видаляти.
    static let sampleFiles: [String: String] = [
        "README.txt": "Це пісочниця PoshTerm. Усе тут можна видаляти — папка зникне після закриття панелі.\n",
        "notes/todo.txt": "купити каву\nздати ЛР7\nпрочитати про патерн Bridge\n",
        "notes/ideas.md": "# Ідеї\n- темна тема\n- split\n",
        "reports/2025.csv": "month,sum\nJan,120\nFeb,95\nMar,143\n",
        "reports/2026.csv": "month,sum\nJan,130\nFeb,101\n",
        "photos/cat.jpg": "(не справжнє фото)\n",
        "scripts/hello.ps1": "param([string]$Name = 'світ')\n\"Привіт, $Name!\"\n",
    ]

    override func prepareLaunch(in directory: String) throws -> (directory: String, environment: [String: String]) {
        if folder == nil {
            let created = root.appendingPathComponent(String(UUID().uuidString.prefix(8)), isDirectory: true)
            do {
                for (path, text) in Self.sampleFiles {
                    let file = created.appendingPathComponent(path)
                    try FileManager.default.createDirectory(at: file.deletingLastPathComponent(),
                                                            withIntermediateDirectories: true)
                    try Data(text.utf8).write(to: file)
                }
            } catch {
                throw BackendError(message: "Не вдалося створити пісочницю: \(error.localizedDescription)")
            }
            // /var → /private/var: pwsh повідомляє справжній шлях, і «~» у промпті має з ним збігатися.
            // (resolvingSymlinksInPath тут не годиться: він навпаки відкидає /private.)
            folder = URL(fileURLWithPath: Self.realPath(created.path), isDirectory: true)
        }
        // Перезапуск pwsh після збою — у ту саму пісочницю, зі збереженими змінами.
        let path = folder!.path
        return (path, ["HOME": path])
    }

    static func realPath(_ path: String) -> String {
        guard let resolved = realpath(path, nil) else { return path }
        defer { free(resolved) }
        return String(cString: resolved)
    }

    override func didStop() {
        if let folder { try? FileManager.default.removeItem(at: folder) }
        folder = nil
    }
}
