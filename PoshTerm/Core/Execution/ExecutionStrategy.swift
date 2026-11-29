import Foundation

// Лабораторна робота 4 — патерн «Стратегія» (Strategy).
//
// Один рядок вводу можна виконати трьома різними алгоритмами:
// передати в сесію PowerShell, запустити файл окремим процесом або спитати AI-помічника.
// Кожен алгоритм винесено в окремий клас-стратегію з однаковим інтерфейсом
// `ExecutionStrategy`, а контекст `CommandDispatcher` лише обирає стратегію і викликає її.
// У Swift роль інтерфейсу з посібника виконує протокол (protocol).

/// Яким алгоритмом виконується рядок.
enum ExecutionKind: String, CaseIterable, Sendable {
    case powershell
    case executable
    case ai

    var title: String {
        switch self {
        case .powershell: return "PowerShell"
        case .executable: return "Виконуваний файл"
        case .ai: return "AI-помічник"
        }
    }

    var shortTitle: String {
        switch self {
        case .powershell: return "PowerShell"
        case .executable: return "Файл"
        case .ai: return "AI"
        }
    }

    /// Значок SF Symbols для рядка вводу.
    var symbol: String {
        switch self {
        case .powershell: return "terminal"
        case .executable: return "play.rectangle"
        case .ai: return "sparkles"
        }
    }
}

/// Режим роботи, який користувач обирає перемикачем у вікні.
/// «Авто» — стратегію визначає сам рядок (префікс `??`, шлях до файлу), інші — фіксують стратегію.
enum ExecutionMode: String, CaseIterable, Identifiable, Sendable {
    case auto
    case powershell
    case executable
    case ai

    var id: String { rawValue }

    var title: String {
        switch self {
        case .auto: return "Авто"
        case .powershell: return "PowerShell"
        case .executable: return "Файл"
        case .ai: return "AI"
        }
    }

    /// Стратегія, закріплена режимом; `nil` — автоматичний вибір.
    var fixedKind: ExecutionKind? {
        switch self {
        case .auto: return nil
        case .powershell: return .powershell
        case .executable: return .executable
        case .ai: return .ai
        }
    }
}

/// Вхідні дані стратегії. Лише дані, а не посилання на контекст —
/// тому стратегії не прив'язані до конкретного класу контексту.
struct ExecutionRequest: Sendable, Equatable {
    /// Рядок без службового префікса (наприклад, без `??`).
    var input: String
    /// Поточна папка сесії.
    var workingDirectory: String
}

/// Пропозиція AI-помічника: команда, пояснення українською і ознака небезпечної дії.
struct CommandSuggestion: Codable, Equatable, Sendable {
    var command: String
    var explanation: String
    var dangerous: Bool
}

/// Результат будь-якої стратегії.
struct ExecutionResult: Sendable, Equatable {
    var exitCode: Int
    /// Є лише в AI-стратегії: команда, яку користувач може виконати після перевірки.
    var suggestion: CommandSuggestion? = nil
}

/// Куди стратегія пише рядки виводу. Реалізує `TerminalSession` (рядки йдуть у поточний блок).
@MainActor
protocol ExecutionOutput: AnyObject, Sendable {
    func write(_ line: String, isError: Bool)
}

/// Спільний інтерфейс усіх стратегій виконання (Strategy з посібника).
@MainActor
protocol ExecutionStrategy: AnyObject {
    var kind: ExecutionKind { get }

    /// Чи впізнає стратегія цей рядок у режимі «Авто».
    func canHandle(_ input: String, in directory: String) -> Bool

    /// Прибирає службовий префікс, який бачить лише контекст.
    func prepare(_ input: String) -> String

    /// Сам алгоритм виконання.
    func execute(_ request: ExecutionRequest, output: any ExecutionOutput) async -> ExecutionResult

    /// ⌃C / кнопка «Зупинити».
    func cancel()
}

extension ExecutionStrategy {
    func prepare(_ input: String) -> String {
        input.trimmingCharacters(in: .whitespacesAndNewlines)
    }
}
