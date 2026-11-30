import Foundation
import PoshTermServerCore
import PoshTermShared

// poshterm-server — серверна частина PoshTerm (ЛР9).
// Запуск: swift run poshterm-server [--port 7878] [--host 127.0.0.1] [--keep 15] [--no-history]

var host = ServerProtocol.defaultHost
var port = ServerProtocol.defaultPort
var keepMinutes = 15.0
var useHistory = true

var arguments = CommandLine.arguments.dropFirst().makeIterator()
while let argument = arguments.next() {
    switch argument {
    case "--port", "-p":
        guard let value = arguments.next().flatMap(UInt16.init) else { print("--port needs a number"); exit(2) }
        port = value
    case "--host":
        guard let value = arguments.next() else { print("--host needs an address"); exit(2) }
        host = value
    case "--keep":
        guard let value = arguments.next().flatMap(Double.init) else { print("--keep needs minutes"); exit(2) }
        keepMinutes = value
    case "--no-history":
        useHistory = false
    case "--help", "-h":
        print("""
            poshterm-server — PowerShell/zsh session server for PoshTerm (lab 9, client-server)
              --port N       TCP port (default \(ServerProtocol.defaultPort))
              --host ADDR    interface to listen on (default \(ServerProtocol.defaultHost) — this Mac only)
              --keep MIN     keep detached idle sessions for MIN minutes (default 15)
              --no-history   do not write commands to SQLite
            """)
        exit(0)
    default:
        print("Unknown option \(argument). See --help"); exit(2)
    }
}

let log = ServerLog()
var history: HistoryStore?
if useHistory {
    do {
        history = try HistoryStore()
        log("History: \(history!.path) (\(history!.count()) commands)")
    } catch {
        log("History disabled: \(error)")
    }
}
if host != ServerProtocol.defaultHost && host != "localhost" {
    log("WARNING: listening on \(host) — anyone who can reach this address gets a shell without a password")
}

let server = SessionServer(host: host, port: port, history: history, log: log, detachedLifetime: keepMinutes * 60)
do {
    try server.start { result in
        if case .failure = result { exit(1) }
    }
} catch {
    log("Cannot start: \(error)")
    exit(1)
}

// ⌃C у вікні сервера — акуратно завершити всі оболонки.
signal(SIGINT, SIG_IGN)
let stopSignal = DispatchSource.makeSignalSource(signal: SIGINT, queue: .main)
stopSignal.setEventHandler {
    log("Stopping…")
    server.stop()
    exit(0)
}
stopSignal.resume()

dispatchMain()
