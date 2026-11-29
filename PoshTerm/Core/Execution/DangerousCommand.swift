import Foundation

/// Проста перевірка «чи може команда незворотно зашкодити»: видалення, перезапис, sudo.
/// Потрібна для жовтої плашки біля пропозицій AI.
enum DangerousCommand {
    static let patterns = [
        #"\bRemove-Item\b.*\s-(Recurse|Force)\b"#,
        #"\b(rm|del|ri)\s+.*-[a-z]*[rf]"#,
        #"\bsudo\b"#,
        #"\b(Format-Volume|Clear-Disk|Clear-Content|Stop-Computer|Restart-Computer)\b"#,
        #"\bdiskutil\s+(erase|zero|partition)"#,
        #"\bSet-Content\b|\bOut-File\b|>\s*[^&]"#,
        #"\bchmod\s+-R\b|\bchown\s+-R\b"#,
    ]

    static func check(_ command: String) -> Bool {
        patterns.contains { command.range(of: $0, options: [.regularExpression, .caseInsensitive]) != nil }
    }
}
