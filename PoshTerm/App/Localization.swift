import Foundation
import Combine

/// Мова інтерфейсу PoshTerm (вкладка «Загальні» в налаштуваннях або `:lang en`).
///
/// Тексти в коді пишуться українською — це водночас і ключ перекладу. Функція `L(_:)` повертає
/// або сам ключ, або переклад зі словника `Localization.english`. Новій мові досить додати
/// case і словник — жодного виду змінювати не треба.
enum AppLanguage: String, CaseIterable, Identifiable, Sendable {
    case ukrainian = "uk"
    case english = "en"

    var id: String { rawValue }

    /// Назва мови нею самою — так її впізнає людина, що не знає поточної мови інтерфейсу.
    var nativeName: String {
        switch self {
        case .ukrainian: return "Українська"
        case .english: return "English"
        }
    }

    static let defaultsKey = "appLanguage"

    /// Застосунок запущено як хост unit-тестів.
    static let isTesting = NSClassFromString("XCTestCase") != nil

    /// Поточна мова. Змінюється лише на головному потоці (`LanguageStore`); читати можна звідусіль.
    nonisolated(unsafe) static var current: AppLanguage = stored()

    /// Збережений вибір; у unit-тестах завжди українська, щоб тексти не залежали від налаштувань Mac.
    static func stored() -> AppLanguage {
        if isTesting { return .ukrainian }
        return UserDefaults.standard.string(forKey: defaultsKey).flatMap(AppLanguage.init(rawValue:)) ?? .ukrainian
    }
}

/// Перемикач мови для SwiftUI: вигляди, що спостерігають за ним, перемальовуються одразу,
/// без перезапуску застосунку.
@MainActor
final class LanguageStore: ObservableObject {
    static let shared = LanguageStore()

    @Published var language: AppLanguage = AppLanguage.current {
        didSet {
            AppLanguage.current = language
            // Тести не змінюють вибір користувача.
            if !AppLanguage.isTesting {
                UserDefaults.standard.set(language.rawValue, forKey: AppLanguage.defaultsKey)
            }
        }
    }
}

/// Текст інтерфейсу поточною мовою. Ключ — український текст.
func L(_ key: String) -> String {
    switch AppLanguage.current {
    case .ukrainian: return key
    case .english: return Localization.english[key] ?? key
    }
}

/// Текст з підстановками у стилі `String(format:)`: `L("Розмір шрифту: %ld pt", 14)`.
func L(_ key: String, _ arguments: CVarArg...) -> String {
    String(format: L(key), arguments: arguments)
}
