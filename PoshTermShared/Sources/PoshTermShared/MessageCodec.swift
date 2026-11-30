import Foundation

/// Перетворення повідомлень у байти для TCP і назад.
///
/// TCP — це потік байтів без меж повідомлень: один `receive` може принести пів повідомлення
/// або три одразу. Тому кожне повідомлення йде кадром: 4 байти довжини (UInt32, big-endian),
/// потім стільки байтів JSON. `FrameDecoder` збирає байти і віддає лише повні кадри.
public enum MessageCodec {
    public static let headerSize = 4

    /// Повідомлення → кадр «довжина + JSON».
    public static func frame<Message: Encodable>(_ message: Message) throws -> Data {
        let encoder = JSONEncoder()
        encoder.dateEncodingStrategy = .iso8601
        let json = try encoder.encode(message)
        var length = UInt32(json.count).bigEndian
        var data = Data(bytes: &length, count: headerSize)
        data.append(json)
        return data
    }

    /// JSON одного кадру → повідомлення.
    public static func decode<Message: Decodable>(_ type: Message.Type, from payload: Data) throws -> Message {
        let decoder = JSONDecoder()
        decoder.dateDecodingStrategy = .iso8601
        return try decoder.decode(type, from: payload)
    }
}

public enum FrameError: Error, Equatable, CustomStringConvertible {
    case tooLarge(Int)

    public var description: String {
        switch self {
        case .tooLarge(let size): return "frame too large: \(size) bytes"
        }
    }
}

/// Збирає байти з мережі в повні кадри.
public struct FrameDecoder: Sendable {
    private var buffer = Data()

    public init() {}

    /// Скільки байтів чекає на продовження кадру.
    public var pendingBytes: Int { buffer.count }

    /// Додати отримані байти; повертає JSON усіх кадрів, що вже прийшли повністю.
    public mutating func append(_ data: Data) throws -> [Data] {
        buffer.append(data)
        var frames: [Data] = []
        while buffer.count >= MessageCodec.headerSize {
            let start = buffer.startIndex
            let length = buffer[start..<start + MessageCodec.headerSize]
                .reduce(0) { ($0 << 8) | Int($1) }
            guard length <= ServerProtocol.maxFrameSize else { throw FrameError.tooLarge(length) }
            guard buffer.count >= MessageCodec.headerSize + length else { break }
            let body = start + MessageCodec.headerSize
            frames.append(Data(buffer[body..<body + length]))
            buffer = Data(buffer[(body + length)...])
        }
        return frames
    }
}
