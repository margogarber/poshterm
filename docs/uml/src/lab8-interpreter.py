#!/usr/bin/env python3
"""Діаграми класів ЛР8 (патерн «Інтерпретатор») → src/lab8-*.dot і lab8-*.png (потрібен Graphviz).

1. lab8-interpreter.png — підсвічування: лексери PowerShell / zsh → синтаксичне дерево → контекст.
2. lab8-directives.png — міні-мова вбудованих команд (:theme, :split, :shell …).
"""
import html, pathlib, subprocess

HERE = pathlib.Path(__file__).resolve().parent


def node(name, stereo, title, attrs=(), ops=(), head="#EEF4FB", dashed=False):
    esc = lambda items: [html.escape(item, quote=False) for item in items]
    stereo, title, attrs, ops = html.escape(stereo), html.escape(title), esc(attrs), esc(ops)
    rows = [f'<TR><TD BGCOLOR="{head}" CELLPADDING="4"><FONT POINT-SIZE="9">«{stereo}»</FONT><BR/><B>{title}</B></TD></TR>']
    for part in (attrs, ops):
        if part:
            rows.append('<TR><TD ALIGN="LEFT" BALIGN="LEFT" CELLPADDING="4">' + '<BR/>'.join(part) + '</TD></TR>')
    color = "#8A99AB" if dashed else "#2F3B4A"
    style = ' STYLE="dashed"' if dashed else ''
    return f'{name} [label=<<TABLE BORDER="1" CELLBORDER="1" CELLSPACING="0" COLOR="{color}" BGCOLOR="white"{style}>{"".join(rows)}</TABLE>>];'


def render(name, nodes, edges, extra):
    dot = ['digraph G { graph [fontname="DejaVu Sans", rankdir=TB, nodesep=0.35, ranksep=0.65, dpi=200, pad=0.2, newrank=true];',
           'node [shape=plain, fontname="DejaVu Sans", fontsize=11]; edge [fontname="DejaVu Sans", fontsize=9, color="#333333"];']
    dot += nodes + [e + ';' for e in edges] + extra + ['}']
    src = HERE / f"{name}.dot"
    src.write_text("\n".join(dot), encoding="utf-8")
    subprocess.run(["dot", "-Tpng", str(src), "-o", str(HERE.parent / f"{name}.png")], check=True)


GREEN, RED, YELLOW, GREY = "#EAF7EE", "#FDEDEC", "#FFF4D6", "#F2F2F2"

# ---------- 1. Підсвічування ----------
N1 = [
    node("client", "Client", "SyntaxHighlighter",
         ops=["+ analyze(text, dialect): SyntaxAnalysis", "+ highlight(text, palette, dialect)",
              "+ colors(for:palette:dialect:)", "використовують: OutputRenderer,", "PromptField (рядок вводу), SettingsView"],
         head=GREEN),
    node("parser", "Parser", "SyntaxParser",
         attrs=["- lexemes: [Lexeme]", "- position: Int"],
         ops=["+ parse(text, dialect): ScriptExpression", "- parseScript / parsePipeline", "- parseCommand", "+ terminal(for: Lexeme)"],
         head=GREY),
    node("lexer", "protocol", "ShellLexer", ops=["+ tokenize(text): [Lexeme]"]),
    node("pslex", "Lexer", "PowerShellLexer", attrs=["keywords, wordOperators (-gt, -like)"], ops=["$var, -Param, 10MB, <# #>"], head=YELLOW),
    node("zshlex", "Lexer · ЛР8 zsh", "ZshLexer", attrs=["keywords (then, fi, done)"], ops=["$HOME, -la, NAME=value, 2>&1"], head=YELLOW),
    node("ctx", "Context", "HighlightContext",
         attrs=["+ dialect: ShellDialect", "+ spans: [Span]", "+ commands: [CommandUsage]", "+ hasUnclosedGroup"],
         ops=["+ mark(range, as: TokenKind)", "+ beginCommand(named:) / endCommand()", "+ recordParameter / recordArgument",
              "+ enterGroup / leaveGroup"], head=RED),
    node("expr", "protocol · AbstractExpression", "SyntaxExpression", ops=["+ interpret(_ context: HighlightContext)"]),
    node("script", "NonterminalExpression", "ScriptExpression", attrs=["statements: [SyntaxExpression]"], ops=["Pipeline (; Pipeline)*"], head=YELLOW),
    node("pipe", "NonterminalExpression", "PipelineExpression", attrs=["commands: [CommandExpression]", "pipes: [OperatorExpression]"], ops=["Command ('|' Command)*"], head=YELLOW),
    node("cmd", "NonterminalExpression", "CommandExpression", attrs=["name: CommandNameExpression?", "elements: [SyntaxExpression]"], ops=["Name? Element*"], head=YELLOW),
    node("group", "NonterminalExpression", "GroupExpression", attrs=["open, close: Lexeme", "body: ScriptExpression"], ops=["( Script ) | { Script }"], head=YELLOW),
    node("terms", "TerminalExpression ×8", "Листки дерева",
         ops=["CommandNameExpression → cmdlet", "ParameterExpression → parameter", "VariableExpression → variable",
              "LiteralExpression → string / number", "OperatorExpression → operator", "KeywordExpression → keyword",
              "CommentExpression → comment", "ArgumentExpression → без кольору"], head=YELLOW),
    node("danger", "Друге використання дерева", "DangerRules",
         ops=["+ isDangerous(CommandUsage): Bool", "Remove-Item -Recurse, rm -rf, sudo"], head=GREY),
]
E1 = [
    'client -> parser [arrowhead=vee, label=" 1. parse"]',
    'client -> ctx [arrowhead=vee, label=" 2. створює"]',
    'client -> expr [arrowhead=vee, style=dashed, label=" 3. interpret(context)"]',
    'parser -> lexer [arrowhead=vee, label=" лексеми"]',
    'lexer -> pslex [dir=back, arrowtail=onormal, style=dashed]',
    'lexer -> zshlex [dir=back, arrowtail=onormal, style=dashed]',
    'parser -> script [arrowhead=vee, style=dashed, label=" будує дерево"]',
    'expr -> script [dir=back, arrowtail=onormal, style=dashed]',
    'expr -> pipe [dir=back, arrowtail=onormal, style=dashed]',
    'expr -> cmd [dir=back, arrowtail=onormal, style=dashed]',
    'expr -> group [dir=back, arrowtail=onormal, style=dashed]',
    'expr -> terms [dir=back, arrowtail=onormal, style=dashed]',
    'script -> pipe [arrowtail=diamond, dir=back, label=" *"]',
    'pipe -> cmd [arrowtail=diamond, dir=back, label=" 1..*"]',
    'cmd -> terms [arrowtail=diamond, dir=back, label=" *"]',
    'cmd -> group [arrowtail=diamond, dir=back, label=" *"]',
    'group -> script [arrowhead=vee, style=bold, color="#C0392B", fontcolor="#C0392B", label=" рекурсія"]',
    'ctx -> danger [arrowhead=vee, style=dotted, label=" commands"]',
]
X1 = ['{rank=same; client; ctx;}', '{rank=same; parser; expr;}', '{rank=same; lexer; script;}',
      '{rank=same; pslex; zshlex; pipe; danger;}']
render("lab8-interpreter", N1, E1, X1)

# ---------- 2. Міні-мова вбудованих команд ----------
N2 = [
    node("run", "Client · команда ЛР5", "RunDirectiveCommand",
         attrs=["+ text: String"], ops=["+ execute(): parse → interpret →", "   блок виводу + історія"], head=GREEN),
    node("dparser", "Parser", "DirectiveParser",
         attrs=["+ catalog: [Entry]"], ops=["+ isDirective(text): Bool", "+ parse(text) throws → DirectiveExpression"], head=GREY),
    node("dctx", "protocol · Context", "DirectiveContext",
         attrs=["+ theme, workspace, pane"], ops=["+ perform(TerminalCommand): Bool", "+ helpCard(for:)", "+ print(_:) / runInShell(_:)"], head=RED),
    node("tctx", "Context", "TerminalDirectiveContext", attrs=["center: CommandCenter", "lines: [OutputLine]"], head=RED),
    node("dexpr", "protocol · AbstractExpression", "DirectiveExpression", ops=["+ interpret(_ context) throws"]),
    node("seq", "NonterminalExpression", "SequenceDirective", attrs=["parts: [DirectiveExpression]"], ops=[":theme light; :font 16"], head=YELLOW),
    node("dterms", "TerminalExpression", "Вбудовані команди",
         ops=["ThemeDirective        :theme dark", "FontSizeDirective     :font 14", "WindowSizeDirective   :size 120x40",
              "SplitDirective        :split", "NewTabDirective       :tab zsh", "ShellDirective        :shell zsh",
              "LanguageDirective     :lang en", "HelpDirective         :help ls", "ClearDirective        :clear"], head=YELLOW),
    node("cmds", "Команди ЛР5 (Receiver — вікно)", "TerminalCommand",
         ops=["ApplyThemeCommand, SplitPaneCommand,", "NewShellTabCommand, SwitchBackendCommand,", "ClearScreenCommand → журнал і ⌥⌘Z"], head=GREY),
]
E2 = [
    'run -> dparser [arrowhead=vee, label=" parse(text)"]',
    'run -> tctx [arrowhead=vee, label=" створює"]',
    'dparser -> dexpr [arrowhead=vee, style=dashed, label=" будує"]',
    'dctx -> tctx [dir=back, arrowtail=onormal, style=dashed]',
    'dexpr -> seq [dir=back, arrowtail=onormal, style=dashed]',
    'dexpr -> dterms [dir=back, arrowtail=onormal, style=dashed]',
    'seq -> dexpr [arrowhead=odiamond, dir=back, arrowtail=odiamond, label=" 1..*"]',
    'dterms -> dctx [arrowhead=vee, style=dashed, label=" interpret(context)"]',
    'tctx -> cmds [arrowhead=vee, label=" perform"]',
]
X2 = ['{rank=same; run; dparser;}', '{rank=same; dexpr; tctx;}', '{rank=same; seq; dterms; cmds;}']
render("lab8-directives", N2, E2, X2)
print("ok")
