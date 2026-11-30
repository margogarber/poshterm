#!/usr/bin/env python3
"""Діаграма класів ЛР7 (патерн «Міст») → src/lab7-bridge.dot і lab7-bridge.png (потрібен Graphviz)."""
import pathlib, subprocess

HERE = pathlib.Path(__file__).resolve().parent

def node(name, stereo, title, attrs=(), ops=(), head="#EEF4FB", dashed=False):
    rows = [f'<TR><TD BGCOLOR="{head}" CELLPADDING="4"><FONT POINT-SIZE="9">«{stereo}»</FONT><BR/><B>{title}</B></TD></TR>']
    for part in (attrs, ops):
        if part:
            rows.append('<TR><TD ALIGN="LEFT" BALIGN="LEFT" CELLPADDING="4">' + '<BR/>'.join(part) + '</TD></TR>')
    color = "#8A99AB" if dashed else "#2F3B4A"
    style = ' STYLE="dashed"' if dashed else ''
    return f'{name} [label=<<TABLE BORDER="1" CELLBORDER="1" CELLSPACING="0" COLOR="{color}" BGCOLOR="white"{style}>{"".join(rows)}</TABLE>>];'

N = [
    node("client", "Client · UI і команди", "Хто обирає комбінацію",
         ops=["AppEnvironment.makePane(in:backend:isPrivate:)", "AppEnvironment.makeBackend(_ kind)",
              "BackendMenu (меню в рядку вводу)", "SwitchBackendCommand ⌃⌥1…3 (ЛР5)",
              "NewPrivateTabCommand ⇧⌘N (ЛР5)"], head="#EAF7EE"),
    node("ts", "Abstraction", "TerminalSession",
         attrs=["+ blocks: [OutputBlock]", "+ state, workingDirectory, prompt", "+ backendKind: BackendKind",
                "# backend: SessionBackend  ◆ міст", "+ history: HistoryRepository"],
         ops=["+ runInPwsh(_ cmd) async: Int", "+ interruptPwsh()", "+ switchBackend(to:): Bool",
              "+ beginBlock / endBlock", "# recordStart(_:source:): Int64?", "# recordFinish(id:exitCode:durationMs:)",
              "# recentCommands(limit:): [String]", "# greeting, isPrivate"], head="#FDEDEC"),
    node("inter", "RefinedAbstraction", "InteractiveSession",
         ops=["+ recordStart → INSERT history_entry", "+ recordFinish → UPDATE (код, тривалість)",
              "+ recentCommands → з БД (усі вкладки)"], head="#FFF4D6"),
    node("priv", "RefinedAbstraction", "PrivateSession",
         attrs=["- commands: [String] (лише в пам'яті)"],
         ops=["+ recordStart → у пам'ять, не в БД", "+ recentCommands → лише цієї вкладки",
              "+ greeting = «Приватна сесія…»"], head="#FFF4D6"),
    node("sb", "protocol · Implementor", "SessionBackend",
         attrs=["+ kind: BackendKind", "+ detail, homeDirectory: String", "+ onEvent: (BackendEvent) → Void",
                "+ isReady: Bool"],
         ops=["+ start(in directory) throws", "+ run(_ command) async: CommandOutcome", "+ interrupt()", "+ stop()"]),
    node("ev", "enum", "BackendEvent",
         attrs=["ready(directory)", "output(text, isError)", "terminated(status, duringStartup)"]),
    node("local", "ConcreteImplementor", "LocalPwshBackend",
         attrs=["- process: PwshProcess", "- pendingMarker: String?"],
         ops=["+ start / run / interrupt / stop", "# prepareLaunch(in:) → папка, оточення", "# didStop()"], head="#FFF4D6"),
    node("sand", "ConcreteImplementor", "SandboxPwshBackend",
         attrs=["- folder: URL? (тимчасова)", "+ sampleFiles"],
         ops=["+ prepareLaunch → створити папку, HOME", "+ didStop → видалити папку"], head="#FFF4D6"),
    node("demo", "ConcreteImplementor", "DemoBackend",
         attrs=["- files: вигадана ФС у пам'яті", "- directory: String"],
         ops=["+ run: Get-Location, Set-Location,", "   Get-ChildItem, Get-Content,", "   Write-Output, Start-Sleep…"], head="#FFF4D6"),
    node("remote", "ConcreteImplementor · ЛР9", "RemoteServerBackend",
         ops=["NWConnection → poshterm-server :7878"], head="#F2F2F2", dashed=True),
    node("proc", "Service · ЛР3", "PwshProcess", ops=["Process + Pipe, рядки stdout/stderr"], head="#F2F2F2"),
]

E = [
    'client -> ts [arrowhead=vee, label=" створює /\\n switchBackend"]',
    'client -> sb [arrowhead=vee, style=dashed, label=" makeBackend(kind)"]',
    'ts -> sb [arrowtail=diamond, dir=back, penwidth=2.2, color="#C0392B", fontcolor="#C0392B", fontsize=10, label=<  <B>backend</B><BR/>  «міст»>]',
    'ts -> inter [dir=back, arrowtail=onormal]',
    'ts -> priv [dir=back, arrowtail=onormal]',
    'sb -> local [dir=back, arrowtail=onormal, style=dashed]',
    'sb -> demo [dir=back, arrowtail=onormal, style=dashed]',
    'sb -> remote [dir=back, arrowtail=onormal, style=dashed, color="#8A99AB"]',
    'local -> sand [dir=back, arrowtail=onormal]',
    'local -> proc [arrowhead=vee, label=" 1"]',
    'sb -> ev [arrowhead=vee, style=dotted, label=" надсилає"]',
]

dot = ['digraph G { graph [fontname="DejaVu Sans", rankdir=TB, nodesep=0.5, ranksep=0.7, dpi=200, pad=0.2, newrank=true];',
       'node [shape=plain, fontname="DejaVu Sans", fontsize=11]; edge [fontname="DejaVu Sans", fontsize=9, color="#333333"];']
dot += N + [e + ';' for e in E]
dot += ['{rank=same; ts; sb; ev;}', '{rank=same; inter; priv; local; demo; remote;}', 'ts -> sb [style=invis, weight=0];',
        'inter -> priv -> local -> demo -> remote [style=invis];', '}']
src = HERE / "lab7-bridge.dot"
src.write_text("\n".join(dot), encoding="utf-8")
subprocess.run(["dot", "-Tpng", str(src), "-o", str(HERE.parent / "lab7-bridge.png")], check=True)
print("ok")
