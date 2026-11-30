import Foundation

/// Що потрібно стратегії PowerShell від сесії: виконати рядок у постійному процесі pwsh
/// і перервати його. Реалізує `TerminalSession`.
@MainActor
protocol PowerShellHost: AnyObject {
    /// Надсилає команду в pwsh і чекає маркер кінця. Повертає код виходу.
    func runInPwsh(_ command: String) async -> Int
    func interruptPwsh()
}

/// Стратегія 1: команда виконується в постійній сесії PowerShell 7,
/// тому `cd`, змінні й імпортовані модулі зберігаються між командами.
/// У режимі «Авто» — стратегія за замовчуванням: бере все, що не впізнали інші.
@MainActor
final class PowerShellStrategy: ExecutionStrategy {
    let kind: ExecutionKind = .powershell
    private weak var host: (any PowerShellHost)?

    init(host: any PowerShellHost) {
        self.host = host
    }

    func canHandle(_ input: String, in directory: String) -> Bool {
        true
    }

    func execute(_ request: ExecutionRequest, output: any ExecutionOutput) async -> ExecutionResult {
        guard let host else {
            output.write(L("Сесія оболонки недоступна"), isError: true)
            return ExecutionResult(exitCode: 127)
        }
        // Вивід pwsh приходить у сесію рядок за рядком і сам потрапляє в поточний блок.
        let code = await host.runInPwsh(request.input)
        return ExecutionResult(exitCode: code)
    }

    func cancel() {
        host?.interruptPwsh()
    }
}
