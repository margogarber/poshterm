import Foundation

/// Конкретна реалізація 4 мосту (ЛР8): звичайна оболонка macOS — zsh, як у Terminal.app.
///
/// Сесія, вкладки, split, історія, блоки виводу й підсвічування працюють з нею так само,
/// як із PowerShell: для мосту це просто ще одна реалізація `SessionBackend`.
/// Відрізняється лише «протокол» спілкування з процесом і мова (`ShellDialect.zsh`),
/// за якою інтерпретатор ЛР8 обирає лексер.
///
/// Запуск `zsh -f -s`: команди читаються зі stdin, ~/.zshrc не виконується (як -NoProfile у pwsh),
/// щоб чужі плагіни, що чекають на справжній термінал, не зламали сесію.
@MainActor
final class LocalZshBackend: LocalShellBackend {
    nonisolated static let defaultPath = "/bin/zsh"

    init(zshURL: URL? = LocalZshBackend.locate()) {
        super.init(shellURL: zshURL)
    }

    nonisolated static func locate() -> URL? {
        FileManager.default.isExecutableFile(atPath: defaultPath) ? URL(fileURLWithPath: defaultPath) : nil
    }

    override var kind: BackendKind { .zsh }
    override var dialect: ShellDialect { .zsh }
    override var detail: String { shellURL?.path ?? L("zsh не знайдено") }
    override var launchArguments: [String] { ["-f", "-s"] }

    override func missingShellError() -> BackendError {
        BackendError(message: L("zsh не знайдено за шляхом %@", Self.defaultPath),
                     summary: L("zsh не знайдено"))
    }

    /// Застосунки з Finder часто запускаються без LANG — тоді `ls` показує «?» замість кирилиці.
    override func prepareLaunch(in directory: String) throws -> (directory: String, environment: [String: String]) {
        let launch = try super.prepareLaunch(in: directory)
        var environment = launch.environment
        if ProcessInfo.processInfo.environment["LANG"] == nil { environment["LANG"] = "en_US.UTF-8" }
        // Курсова: кольори утиліт (ANSI) тепер розбирає AnsiParser, тож вмикаємо їх і без справжнього терміналу.
        environment["TERM"] = "xterm-256color"
        environment["CLICOLOR"] = "1"
        environment["CLICOLOR_FORCE"] = "1"                   // ls -G фарбує і у вивід через канал
        environment["GIT_CONFIG_COUNT"] = "1"                 // git status/diff/log — теж кольорові
        environment["GIT_CONFIG_KEY_0"] = "color.ui"
        environment["GIT_CONFIG_VALUE_0"] = "always"
        return (launch.directory, environment)
    }

    override func startupScript(marker: String) -> String {
        """
        print -r -- "zsh $ZSH_VERSION · $(uname -sr)"
        \(Self.markerCommand(marker, status: "0"))

        """
    }

    /// Команда в `{ … } </dev/null`: група виконується в цій самій оболонці (тож `cd` і змінні
    /// зберігаються), але програма, що читає stdin (`cat` без аргументів), не «з'їсть» рядок маркера.
    override func commandScript(_ command: String, marker: String) -> String {
        "{\n\(command)\n} </dev/null\n__poshterm_status=$?\n\(Self.markerCommand(marker, status: "$__poshterm_status"))\n"
    }

    /// Формат той самий, що в pwsh: «<маркер> True <код> <папка>» — його розбирає базовий клас.
    static func markerCommand(_ marker: String, status: String) -> String {
        "print -r -- \"\(marker) True \(status) $PWD\""
    }

    /// SIGINT отримує не zsh, а програма, яку він зараз виконує (його дочірні процеси):
    /// інакше неінтерактивна оболонка завершилася б разом зі змінними й папкою.
    override func sendInterrupt(to process: PwshProcess) {
        let pkill = Process()
        pkill.executableURL = URL(fileURLWithPath: "/usr/bin/pkill")
        pkill.arguments = ["-INT", "-P", String(process.processIdentifier)]
        do {
            try pkill.run()
        } catch {
            process.interrupt()
        }
    }
}
