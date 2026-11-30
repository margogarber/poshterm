import Foundation

/// Помилки AI-помічника з підказкою, що робити.
enum AssistantError: LocalizedError, Equatable {
    case notRunning(String)
    case modelMissing(String)
    case badResponse(String)

    var errorDescription: String? {
        switch self {
        case .notRunning(let url):
            return L("Ollama не відповідає на %@. Запустіть: brew services start ollama", url)
        case .modelMissing(let model):
            return L("Модель %@ не завантажено. Виконайте: ollama pull %@", model, model)
        case .badResponse(let details):
            return L("Не вдалося розібрати відповідь моделі: %@", details)
        }
    }
}

/// Клієнт локальної моделі Ollama (`POST /api/chat` на localhost:11434).
/// Поле `format` з JSON-схемою змушує модель відповісти об'єктом {command, explanation, dangerous},
/// тому відповідь завжди розбирається. Дані нікуди з комп'ютера не йдуть.
struct OllamaClient: CommandAssistant {
    static let defaultModel = "qwen2.5-coder:7b"
    static let modelKey = "ollamaModel"

    var baseURL = URL(string: "http://localhost:11434")!
    var model: String = UserDefaults.standard.string(forKey: OllamaClient.modelKey) ?? OllamaClient.defaultModel
    var session: URLSession = .shared

    var modelName: String { model }

    func suggest(_ request: AssistantRequest) async throws -> CommandSuggestion {
        var http = URLRequest(url: baseURL.appendingPathComponent("api/chat"))
        http.httpMethod = "POST"
        http.timeoutInterval = 180          // перше звернення завантажує модель у пам'ять
        http.setValue("application/json", forHTTPHeaderField: "Content-Type")
        http.httpBody = try JSONSerialization.data(withJSONObject: body(for: request))

        let result: (Data, URLResponse)
        do {
            result = try await session.data(for: http)
        } catch let error as URLError where error.code != .cancelled {
            throw AssistantError.notRunning(baseURL.absoluteString)
        } catch let error as URLError where error.code == .cancelled {
            throw CancellationError()
        }
        let (data, response) = result

        if let http = response as? HTTPURLResponse, http.statusCode != 200 {
            let text = String(decoding: data, as: UTF8.self)
            if http.statusCode == 404 || text.contains("not found") { throw AssistantError.modelMissing(model) }
            throw AssistantError.badResponse("HTTP \(http.statusCode): \(text.prefix(200))")
        }
        return try Self.parse(data)
    }

    // MARK: - Запит і відповідь

    static var schema: [String: Any] {
        [
            "type": "object",
            "properties": [
                "command": ["type": "string"],
                "explanation": ["type": "string"],
                "dangerous": ["type": "boolean"],
            ],
            "required": ["command", "explanation", "dangerous"],
        ]
    }

    static func systemPrompt(directory: String) -> String {
        """
        You are the command assistant of PoshTerm, a terminal for PowerShell 7 (pwsh) on macOS.
        Turn the user's task into ONE PowerShell 7 command line that works on macOS.
        Rules: use full cmdlet names (Get-ChildItem, not ls; Remove-Item, not rm), macOS paths, \
        no Windows-only cmdlets (Out-GridView, Get-WmiObject). Current directory: \(directory).
        Answer with JSON only:
        "command" — the command line, without explanations or markdown;
        "explanation" — one or two short sentences IN UKRAINIAN about what the command does;
        "dangerous" — true if it deletes or overwrites files, changes system settings, uses sudo \
        or cannot be undone, otherwise false.
        """
    }

    func body(for request: AssistantRequest) -> [String: Any] {
        [
            "model": model,
            "stream": false,
            "format": Self.schema,
            "options": ["temperature": 0.1],
            "messages": [
                ["role": "system", "content": Self.systemPrompt(directory: request.workingDirectory)],
                ["role": "user", "content": request.task],
            ],
        ]
    }

    private struct ChatResponse: Decodable {
        struct Message: Decodable { var content: String }
        var message: Message
    }

    /// Відповідь Ollama: {"message": {"content": "{\"command\": …}"}} — JSON усередині рядка.
    static func parse(_ data: Data) throws -> CommandSuggestion {
        do {
            let chat = try JSONDecoder().decode(ChatResponse.self, from: data)
            return try JSONDecoder().decode(CommandSuggestion.self, from: Data(chat.message.content.utf8))
        } catch {
            throw AssistantError.badResponse(String(decoding: data.prefix(200), as: UTF8.self))
        }
    }
}
