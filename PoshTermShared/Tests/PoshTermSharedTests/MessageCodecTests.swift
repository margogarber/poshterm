import XCTest
@testable import PoshTermShared

/// ЛР9: спільна частина — повідомлення і кадри однаково розуміють клієнт і сервер.
final class MessageCodecTests: XCTestCase {
    func testClientMessageRoundTrip() throws {
        let id = UUID()
        let messages: [ClientMessage] = [
            .hello(client: "PoshTerm", protocolVersion: ServerProtocol.version),
            .openSession(shell: .pwsh, directory: "/Users/margo"),
            .attachSession(selector: "3f2a"),
            .attachSession(selector: nil),
            .runCommand(sessionID: id, commandID: UUID(), text: "Get-ChildItem | Select-Object -First 3"),
            .interrupt(sessionID: id),
            .closeSession(sessionID: id),
            .listSessions,
        ]
        for message in messages {
            var decoder = FrameDecoder()
            let frames = try decoder.append(MessageCodec.frame(message))
            XCTAssertEqual(frames.count, 1)
            XCTAssertEqual(try MessageCodec.decode(ClientMessage.self, from: frames[0]), message)
        }
    }

    func testServerMessageRoundTripKeepsUnicodeAndDates() throws {
        let info = RemoteSessionInfo(id: UUID(), shell: .zsh, directory: "/Users/margo/Документи",
                                     startedAt: Date(timeIntervalSince1970: 1_764_000_000),
                                     isBusy: true, clients: 2, lastCommand: "echo привіт", commandCount: 5)
        let message = ServerMessage.sessionAttached(info, backlog: [OutputChunk(text: "привіт 👋"),
                                                                    OutputChunk(text: "помилка", isError: true)])
        var decoder = FrameDecoder()
        let frames = try decoder.append(MessageCodec.frame(message))
        XCTAssertEqual(try MessageCodec.decode(ServerMessage.self, from: frames[0]), message)
        XCTAssertEqual(info.shortID.count, 8)
    }

    /// TCP може розрізати кадр будь-де і склеїти кілька кадрів — декодер має це витримати.
    func testDecoderHandlesSplitAndJoinedFrames() throws {
        let first = try MessageCodec.frame(ServerMessage.output(sessionID: UUID(), chunk: OutputChunk(text: "один")))
        let second = try MessageCodec.frame(ServerMessage.failure(message: "два"))
        let stream = first + second
        var decoder = FrameDecoder()
        var frames: [Data] = []
        for byte in stream {
            frames += try decoder.append(Data([byte]))
        }
        XCTAssertEqual(frames.count, 2)
        XCTAssertEqual(decoder.pendingBytes, 0)

        var joined = FrameDecoder()
        XCTAssertEqual(try joined.append(stream).count, 2)
    }

    func testDecoderRejectsHugeFrames() {
        var decoder = FrameDecoder()
        XCTAssertThrowsError(try decoder.append(Data([0x7F, 0xFF, 0xFF, 0xFF]))) { error in
            XCTAssertEqual(error as? FrameError, .tooLarge(0x7FFF_FFFF))
        }
    }
}
