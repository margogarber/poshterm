import Foundation
import Combine

/// Контекст патерну «Стратегія».
///
/// Тримає посилання на поточну стратегію (`strategy`) і замінює її залежно від режиму
/// або від самого рядка. Сам диспетчер не знає, як виконується команда:
/// він лише відкриває блок виводу, викликає `strategy.execute` і закриває блок з кодом виходу.
/// Завдяки цьому в ньому немає `if`/`switch` за типом виконання, а нова стратегія
/// (наприклад, віддалений сервер у лабі 9) додається без змін у цьому класі.
@MainActor
final class CommandDispatcher: ObservableObject {
    /// Режим перемикача у вікні: «Авто» або закріплена стратегія.
    @Published var mode: ExecutionMode = .auto
    /// Остання пропозиція AI, що чекає на Enter користувача.
    @Published private(set) var suggestion: CommandSuggestion?
    /// Стратегія, яка зараз виконується (для індикатора і кнопки «Зупинити»).
    @Published private(set) var activeKind: ExecutionKind?

    let session: TerminalSession

    private let powershell: PowerShellStrategy
    private let executable: ExecutableStrategy
    private let assistant: AIAssistStrategy

    /// Поточна стратегія (поле Context.strategy зі схеми патерну).
    private(set) var strategy: any ExecutionStrategy

    init(session: TerminalSession, assistant: any CommandAssistant) {
        self.session = session
        powershell = PowerShellStrategy(host: session)
        executable = ExecutableStrategy()
        self.assistant = AIAssistStrategy(assistant: assistant)
        strategy = powershell
    }

    /// Порядок перевірки в режимі «Авто»: префікс `??` → шлях до файлу → PowerShell (усе інше).
    var strategies: [any ExecutionStrategy] { [assistant, executable, powershell] }

    func strategy(of kind: ExecutionKind) -> any ExecutionStrategy {
        switch kind {
        case .powershell: return powershell
        case .executable: return executable
        case .ai: return assistant
        // Вбудовані команди ЛР8 виконує інтерпретатор ще до диспетчера; сюди вони не потрапляють.
        case .directive: return powershell
        }
    }

    /// Яку стратегію буде обрано для рядка — показується в рядку вводу ще до Enter.
    func strategy(for input: String) -> any ExecutionStrategy {
        if let kind = mode.fixedKind { return strategy(of: kind) }
        let text = input.trimmingCharacters(in: .whitespacesAndNewlines)
        let directory = session.workingDirectory
        return strategies.first { $0.canHandle(text, in: directory) } ?? powershell
    }

    /// Заміна стратегії під час роботи.
    func setStrategy(_ newStrategy: any ExecutionStrategy) {
        strategy = newStrategy
    }

    func canRun(_ input: String, forcing kind: ExecutionKind? = nil) -> Bool {
        let chosen = kind.map(strategy(of:)) ?? strategy(for: input)
        guard !session.isExecuting else { return false }
        return chosen.kind != .powershell || session.isPwshReady || session.canReconnect
    }

    /// Виконати рядок обраною стратегією.
    /// - Parameter kind: примусова стратегія (пропозиція AI завжди виконується в PowerShell).
    @discardableResult
    func run(_ rawInput: String,
             source: CommandSource = .typed,
             forcing kind: ExecutionKind? = nil) async -> ExecutionResult? {
        let input = rawInput.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !input.isEmpty, canRun(input, forcing: kind) else { return nil }

        setStrategy(kind.map(strategy(of:)) ?? strategy(for: input))
        let current = strategy

        if current.kind == .powershell, TerminalSession.clearCommands.contains(input.lowercased()) {
            session.clearScreen(recording: input)
            return ExecutionResult(exitCode: 0)
        }
        let command = current.prepare(input)
        guard !command.isEmpty else { return nil }

        suggestion = nil
        activeKind = current.kind
        // Запит до AI — не команда, тому в історію не пишеться; запропонована команда потрапить туди після Enter.
        session.beginBlock(input, kind: current.kind, source: source, recordInHistory: current.kind != .ai)

        let request = ExecutionRequest(input: command, workingDirectory: session.workingDirectory)
        let result = await current.execute(request, output: session)

        session.endBlock(exitCode: result.exitCode)
        activeKind = nil
        suggestion = result.suggestion
        return result
    }

    func stop() {
        guard activeKind != nil else { return }
        strategy.cancel()
    }

    func dismissSuggestion() {
        suggestion = nil
    }
}
