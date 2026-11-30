import Foundation

/// Журнал сервера: рядок з часом у stdout (те, що видно у вікні Terminal під час демонстрації).
public final class ServerLog {
    public var isEnabled = true
    /// Рядки журналу також ідуть сюди (тести перевіряють їх).
    public var sink: ((String) -> Void)?
    private let formatter: DateFormatter

    public init() {
        formatter = DateFormatter()
        formatter.dateFormat = "HH:mm:ss"
        setvbuf(stdout, nil, _IOLBF, 0)
    }

    public func callAsFunction(_ text: String) {
        let line = "[\(formatter.string(from: Date()))] \(text)"
        sink?(line)
        if isEnabled { print(line) }
    }
}
