#!/usr/bin/env python3
"""Діаграми ЛР9 (клієнт-сервер) → lab9-*.png. Потрібні Graphviz і matplotlib.

1. lab9-architecture.png — діаграма класів архітектури: клієнт (PoshTerm.app), спільна частина
   (PoshTermShared), сервер (poshterm-server).
2. lab9-seq-attach.png — послідовність «закрити вкладку посеред довгої команди і під'єднатися знову».
"""
import html, pathlib, subprocess

HERE = pathlib.Path(__file__).resolve().parent


def node(name, stereo, title, attrs=(), ops=(), head="#EEF4FB"):
    esc = lambda items: [html.escape(item, quote=False) for item in items]
    stereo, title, attrs, ops = html.escape(stereo), html.escape(title), esc(attrs), esc(ops)
    rows = [f'<TR><TD BGCOLOR="{head}" CELLPADDING="4"><FONT POINT-SIZE="9">«{stereo}»</FONT><BR/><B>{title}</B></TD></TR>']
    for part in (attrs, ops):
        if part:
            rows.append('<TR><TD ALIGN="LEFT" BALIGN="LEFT" CELLPADDING="4">' + '<BR/>'.join(part) + '</TD></TR>')
    return f'{name} [label=<<TABLE BORDER="1" CELLBORDER="1" CELLSPACING="0" COLOR="#2F3B4A" BGCOLOR="white">{"".join(rows)}</TABLE>>];'


GREEN, RED, YELLOW, GREY, BLUE = "#EAF7EE", "#FDEDEC", "#FFF4D6", "#F2F2F2", "#EEF4FB"

client = [
    node("session", "Abstraction · ЛР7", "TerminalSession",
         attrs=["- backend: SessionBackend", "+ blocks, state, workingDirectory"],
         ops=["+ runInPwsh(command) async", "+ switchBackend(to:)", "- reconnect() — ЛР9"], head=GREEN),
    node("backend", "protocol · Implementor", "SessionBackend",
         ops=["+ start(in:)", "+ run(command) async → CommandOutcome", "+ interrupt() / stop()", "+ onEvent: (BackendEvent) → Void"]),
    node("local", "ConcreteImplementor", "LocalPwshBackend, LocalZshBackend, SandboxPwshBackend, DemoBackend", head=GREY),
    node("remote", "ConcreteImplementor · ЛР9", "RemoteServerBackend",
         attrs=["- mode: open(shell) | attach(id?)", "- remote: RemoteSessionInfo?", "- pendingCommand: UUID?"],
         ops=["+ run(command): runCommand → чекає commandFinished", "+ stop(): closeSession або від'єднання",
              "- receive(ServerMessage)"], head=YELLOW),
    node("conn", "Client", "ServerConnection",
         attrs=["- connection: NWConnection", "- decoder: FrameDecoder", "+ host, port (налаштування)"],
         ops=["+ open() / send(ClientMessage) / close()", "+ onMessage, onClose", "+ static sessions(), closeSession(id)"], head=YELLOW),
    node("ui", "View · ЛР9", "ShellPicker, LocationMenu, ServerSessionsView",
         ops=["PowerShell | Термінал угорі вікна", "Цей Mac / Сервер, список сесій"], head=GREEN),
    node("attach", "Command · ЛР5", "AttachServerSessionCommand", ops=["+ execute() / undo()", ":attach [id]"], head=GREEN),
]
shared = [
    node("cmsg", "enum, Codable", "ClientMessage",
         ops=["hello, openSession(shell, directory)", "attachSession(selector?)", "runCommand(sessionID, commandID, text)",
              "interrupt, closeSession, listSessions"], head=BLUE),
    node("smsg", "enum, Codable", "ServerMessage",
         ops=["welcome, sessionOpened(info)", "sessionAttached(info, backlog)", "output(sessionID, chunk)",
              "commandFinished(…, exitCode, directory)", "sessionClosed, sessions, failure"], head=BLUE),
    node("info", "struct", "RemoteSessionInfo / OutputChunk",
         attrs=["id, shell, directory, isBusy, clients", "text, isError"], head=BLUE),
    node("codec", "Middleware", "MessageCodec + FrameDecoder",
         ops=["+ frame(message): 4 байти довжини + JSON", "+ append(bytes) → [повні кадри]"], head=BLUE),
]
server = [
    node("srv", "Server", "SessionServer",
         attrs=["- listener: NWListener (127.0.0.1:7878)", "- clients: [Int: ClientConnection]"],
         ops=["+ start() / stop()", "- accept(NWConnection)", "- reap() раз на хвилину"], head=RED),
    node("cc", "Server", "ClientConnection",
         attrs=["- connection: NWConnection", "- decoder: FrameDecoder"], ops=["+ send(ServerMessage)", "- receive() → onMessage"], head=RED),
    node("mgr", "Server · бізнес-логіка", "SessionManager",
         attrs=["- sessions: [UUID: Managed]", "  Managed: clients, backlog (500 рядків)"],
         ops=["+ handle(ClientMessage, from:)", "+ disconnected(client) — сесія живе далі", "- open / attach / run / close"], head=RED),
    node("shell", "Server", "ShellSession", attrs=["- process: pwsh або zsh", "+ directory, isBusy"],
         ops=["+ start() / run(text, commandID)", "+ interrupt() / terminate()"], head=RED),
    node("hist", "Server · дані", "HistoryStore", attrs=["SQLite: poshterm-server.sqlite"],
         ops=["+ recordStart(…) / recordFinish(…)"], head=RED),
]
edges = [
    'session -> backend [arrowhead=vee, label=" backend (міст)"]',
    'backend -> local [dir=back, arrowtail=onormal, style=dashed]',
    'backend -> remote [dir=back, arrowtail=onormal, style=dashed]',
    'remote -> conn [arrowhead=vee, label=" 1"]',
    'ui -> attach [arrowhead=vee, style=dashed, label=" perform"]',
    'attach -> remote [arrowhead=vee, style=dashed, label=" створює"]',
    'conn -> codec [arrowhead=vee, style=dashed]',
    'conn -> cmsg [arrowhead=vee, style=dashed, label=" надсилає"]',
    'cc -> smsg [arrowhead=vee, style=dashed, label=" надсилає"]',
    'cc -> codec [arrowhead=vee, style=dashed]',
    'smsg -> info [arrowhead=vee, style=dashed]',
    'srv -> cc [arrowtail=diamond, dir=back, label=" *"]',
    'cc -> mgr [arrowhead=vee, label=" handle(message)"]',
    'mgr -> shell [arrowtail=diamond, dir=back, label=" *"]',
    'mgr -> hist [arrowhead=vee]',
    'conn -> cc [arrowhead=none, style=bold, color="#C0392B", fontcolor="#C0392B", penwidth=2, label=" TCP 127.0.0.1:7878\\n кадри JSON ", constraint=false]',
]
dot = ['digraph G { graph [fontname="DejaVu Sans", rankdir=TB, nodesep=0.35, ranksep=0.6, dpi=200, pad=0.2, compound=true, newrank=true];',
       'node [shape=plain, fontname="DejaVu Sans", fontsize=11]; edge [fontname="DejaVu Sans", fontsize=9, color="#333333"];',
       'subgraph cluster_client { label=<<B>Клієнтська частина — PoshTerm.app</B>>; fontsize=13; style="rounded"; color="#2E7D32";',
       *client, '}',
       'subgraph cluster_shared { label=<<B>Загальна частина (middleware) — PoshTermShared</B>>; fontsize=13; style="rounded"; color="#1F5FA8";',
       *shared, '}',
       'subgraph cluster_server { label=<<B>Серверна частина — poshterm-server</B>>; fontsize=13; style="rounded"; color="#C0392B";',
       *server, '}',
       *[e + ';' for e in edges],
       '{rank=same; session; ui;}', '{rank=same; backend; attach;}', '{rank=same; cmsg; smsg; info;}',
       '{rank=same; srv;}',
       '}']
src = HERE / "lab9-architecture.dot"
src.write_text("\n".join(dot), encoding="utf-8")
subprocess.run(["dot", "-Tpng", str(src), "-o", str(HERE.parent / "lab9-architecture.png")], check=True)

# ---------- Послідовність: від'єднання і повторне під'єднання ----------
code = (HERE / "sequences.py").read_text(encoding="utf-8")
exec(code.split("# 1. Сценарій")[0])     # функції actor() і draw() з діаграм ЛР3
draw("lab9-seq-attach.png",
     [("user", "Користувач", "actor"),
      ("tab1", "Вкладка 1\n:RemoteServerBackend", "obj"),
      ("srv", "poshterm-server\n:SessionManager", "obj"),
      ("sh", ":ShellSession\n(pwsh)", "obj"),
      ("tab2", "Вкладка 2\n:RemoteServerBackend", "obj")],
     [("msg", "user", "tab1", "«Сервер» угорі вікна"),
      ("msg", "tab1", "srv", "openSession(pwsh, ~/папка)"),
      ("msg", "srv", "sh", "start() — процес pwsh"),
      ("ret", "srv", "tab1", "sessionOpened(info)"),
      ("msg", "user", "tab1", "Start-Sleep 20; \"done\""),
      ("msg", "tab1", "srv", "runCommand(id, commandID, text)"),
      ("msg", "srv", "sh", "run(text)  + запис у SQLite"),
      ("msg", "user", "tab1", "закриває вкладку (⌘W)"),
      ("self", "tab1", "stop(): команда триває → лише від'єднатися"),
      ("async", "tab1", "srv", "TCP закрито"),
      ("self", "srv", "disconnected(): сесія «від'єднана», живе далі"),
      ("ret", "sh", "srv", "вивід «done» → backlog"),
      ("msg", "user", "tab2", ":attach  (або «Сесії сервера…»)"),
      ("msg", "tab2", "srv", "attachSession(nil)"),
      ("ret", "srv", "tab2", "sessionAttached(info, backlog)"),
      ("ret", "tab2", "user", "попередній вивід і результат команди")],
     spacing=3.1)
print("ok")
