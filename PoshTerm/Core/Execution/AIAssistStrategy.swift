import Foundation

/// Що AI-стратегія знає про модель: лише «опис задачі → пропозиція команди».
/// Реалізації: `OllamaClient` (локальна модель) і заглушки в тестах.
protocol CommandAssistant: Sendable {
    var modelName: String { get }
    func suggest(_ request: AssistantRequest) async throws -> CommandSuggestion
}

struct AssistantRequest: Sendable, Equatable {
    /// Що хоче зробити користувач, своїми словами.
    var task: String
    var workingDirectory: String
}

/// Стратегія 3: рядок з `??` — це не команда, а опис задачі для AI-помічника (Ollama).
///
/// Стратегія нічого не виконує сама: вона повертає пропозицію, контекст кладе команду
/// в рядок вводу, а виконується вона лише після Enter користувача.
@MainActor
final class AIAssistStrategy: ExecutionStrategy {
    static let prefix = "??"

    let kind: ExecutionKind = .ai
    private let assistant: any CommandAssistant
    private var request: Task<CommandSuggestion, any Error>?
    /// Курсова: додатковий контекст для наступного запиту (вивід команди, що завершилась помилкою).
    /// У блоці виводу показується лише короткий запит, а модель отримує ще й цей текст.
    var pendingContext: String?

    init(assistant: any CommandAssistant) {
        self.assistant = assistant
    }

    func canHandle(_ input: String, in directory: String) -> Bool {
        input.hasPrefix(Self.prefix)
    }

    func prepare(_ input: String) -> String {
        var text = input.trimmingCharacters(in: .whitespacesAndNewlines)
        if text.hasPrefix(Self.prefix) { text.removeFirst(Self.prefix.count) }
        return text.trimmingCharacters(in: .whitespacesAndNewlines)
    }

    func execute(_ request: ExecutionRequest, output: any ExecutionOutput) async -> ExecutionResult {
        output.write(L("Запит до локальної моделі %@…", assistant.modelName), isError: false)
        let assistant = self.assistant
        let context = pendingContext
        pendingContext = nil
        let task = context.map { request.input + "\n\n" + $0 } ?? request.input
        let question = AssistantRequest(task: task, workingDirectory: request.workingDirectory)
        let call = Task { try await assistant.suggest(question) }
        self.request = call
        defer { self.request = nil }

        do {
            var suggestion = try await call.value
            suggestion.command = suggestion.command.trimmingCharacters(in: .whitespacesAndNewlines)
            guard !suggestion.command.isEmpty else {
                output.write(L("Модель не запропонувала команду. Спробуйте описати задачу інакше."), isError: true)
                return ExecutionResult(exitCode: 1)
            }
            // Модель може помилитись з оцінкою — додаємо власну перевірку.
            suggestion.dangerous = suggestion.dangerous || DangerousCommand.check(suggestion.command)
            output.write(L("Пропозиція: %@", suggestion.command), isError: false)
            if !suggestion.explanation.isEmpty { output.write(suggestion.explanation, isError: false) }
            if suggestion.dangerous {
                output.write(L("⚠︎ Команда може безповоротно змінити або видалити дані — перевірте її."), isError: true)
            }
            output.write(L("Команду вставлено в рядок вводу: Enter — виконати, Esc — скасувати."), isError: false)
            return ExecutionResult(exitCode: 0, suggestion: suggestion)
        } catch is CancellationError {
            output.write(L("Запит до AI скасовано."), isError: true)
            return ExecutionResult(exitCode: 130)
        } catch {
            output.write(error.localizedDescription, isError: true)
            return ExecutionResult(exitCode: 1)
        }
    }

    func cancel() {
        request?.cancel()
    }
}
