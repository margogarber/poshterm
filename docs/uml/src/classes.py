import html, subprocess, sys
def cls(name, attrs=(), ops=(), stereo=None, fill="#FFFDF2"):
    e=html.escape
    head=(f'<FONT POINT-SIZE="9">«{e(stereo)}»</FONT><BR/>' if stereo else "")+f'<B>{e(name)}</B>'
    rows=f'<TR><TD BGCOLOR="{fill}" CELLPADDING="4">{head}</TD></TR>'
    def sec(items):
        if not items: return '<TR><TD HEIGHT="8"></TD></TR>'
        return '<TR><TD ALIGN="LEFT" BALIGN="LEFT" CELLPADDING="4">'+'<BR/>'.join(e(i) for i in items)+'</TD></TR>'
    rows+=sec(attrs)
    if ops is not None: rows+=sec(ops)
    return f'<<TABLE BORDER="1" CELLBORDER="1" CELLSPACING="0" COLOR="#2F3B4A" BGCOLOR="white">{rows}</TABLE>>'
HDR='''digraph G {{ graph [fontname="DejaVu Sans", rankdir={rd}, nodesep={ns}, ranksep={rs}, dpi=200, pad=0.2, splines={sp}];
node [shape=plain, fontname="DejaVu Sans", fontsize=11]; edge [fontname="DejaVu Sans", fontsize=9, color="#333333"];
'''
def render(name, body, rd="TB", ns=0.5, rs=0.7, sp="ortho"):
    src=HDR.format(rd=rd,ns=ns,rs=rs,sp=sp)+body+"}\n"
    open(f"docs/uml/{name}.dot","w").write(src)
    subprocess.run(["dot","-Tpng",f"docs/uml/{name}.dot","-o",f"report/img/{name}.png"],check=True)
N=lambda k,*a,**kw: f'{k} [label={cls(*a,**kw)}];\n'
COMP='dir=back, arrowtail=diamond'
AGG='dir=back, arrowtail=odiamond'
ASSOC='arrowhead=vee'
REAL='style=dashed, arrowhead=onormal'
GEN='arrowhead=onormal'
DEP='style=dashed, arrowhead=vee'

# ---------- domain ----------
b=""
b+=N("win","TerminalWindow",["- id: UUID","- title: String","- layout: Layout"],["+ openTab(): Tab","+ closeTab(tab: Tab)"])
b+=N("tab","Tab",["- id: UUID","- title: String","- workingDirectory: String"],["+ split(): Pane","+ closePane(pane: Pane)"])
b+=N("pane","Pane",["- id: UUID","- isActive: Bool"],["+ run(command: String)","+ clear()"])
b+=N("sess","Session",["- id: UUID","- startedAt: Date","- shellPath: String","- state: SessionState"],["+ start()","+ send(command: String)","+ stop()"])
b+=N("hist","HistoryEntry",["- id: Int64","- command: String","- workingDirectory: String","- exitCode: Int?","- startedAt: Date","- durationMs: Int?","- source: CommandSource"],["+ succeeded: Bool"])
b+=N("prof","Profile",["- id: Int64","- name: String","- fontName: String","- fontSize: Double","- backgroundHex: String","- opacity: Double","- columns: Int","- rows: Int","- isDefault: Bool"],[])
b+=N("tc","TokenColor",["- id: Int64","- tokenKind: TokenKind","- hex: String","- isBold: Bool"],[])
b+=N("help","HelpCard",["- id: Int64","- commandName: String","- summaryUk: String","- examples: [String]"],[])
b+=N("tk","TokenKind",["cmdlet, parameter, string,","variable, number, comment,","operator, keyword"],None,stereo="enumeration",fill="#EEF4FB")
b+=N("cs","CommandSource",["typed, ai, history"],None,stereo="enumeration",fill="#EEF4FB")
b+=N("ss","SessionState",["starting, idle,","running, exited"],None,stereo="enumeration",fill="#EEF4FB")
b+=f'win -> tab [{COMP}, headlabel="1..*", taillabel="1"];\n'
b+=f'tab -> pane [{COMP}, headlabel="1..2", taillabel="1"];\n'
b+=f'pane -> sess [{ASSOC}, headlabel="1", taillabel="1", label=" виконує в "];\n'
b+=f'pane -> prof [{ASSOC}, headlabel="1", taillabel="*", label=" оформлена за "];\n'
b+=f'prof -> tc [{COMP}, headlabel="1..*", taillabel="1"];\n'
b+=f'sess -> hist [{ASSOC}, headlabel="*", taillabel="1", label=" записує "];\n'
b+=f'pane -> help [{DEP}, label=" показує "];\n'
b+=f'tc -> tk [{DEP}]; hist -> cs [{DEP}]; sess -> ss [{DEP}];\n'
b+='{rank=same; win; } {rank=same; prof; sess; help;}\n'
render("domain",b,ns=0.6,rs=0.75)

# ---------- implementation ----------
b=""
P="#EEF4FB"
b+=N("repo","Repository<Entity>",[],["+ all(): [Entity]","+ find(id: Int64): Entity?","+ save(entity: inout Entity)","+ delete(id: Int64)","+ count(): Int"],stereo="protocol",fill=P)
b+=N("grdb","GRDBRepository",["+ dbWriter: DatabaseWriter"],["CRUD за замовчуванням (extension)"],stereo="protocol",fill=P)
b+=N("pr","ProfileRepository",[],["+ defaultProfile(): Profile","+ setDefault(id: Int64)","+ colors(forProfile: Int64): [TokenColor]","+ saveColor(color: inout TokenColor)"],stereo="protocol",fill=P)
b+=N("hr","HistoryRepository",[],["+ recent(limit: Int): [HistoryEntry]","+ search(text: String, limit: Int): [HistoryEntry]","+ finish(id: Int64, exitCode: Int, durationMs: Int)","+ clear()"],stereo="protocol",fill=P)
b+=N("hcr","HelpCardRepository",[],["+ card(for: String): HelpCard?"],stereo="protocol",fill=P)
b+=N("spr","SQLiteProfileRepository",["+ dbWriter: DatabaseWriter"],["+ init(_ database: AppDatabase)"])
b+=N("shr","SQLiteHistoryRepository",["+ dbWriter: DatabaseWriter"],["+ init(_ database: AppDatabase)"])
b+=N("shc","SQLiteHelpCardRepository",["+ dbWriter: DatabaseWriter"],["+ init(_ database: AppDatabase)"])
b+=N("db","AppDatabase",["+ dbWriter: DatabaseWriter","- migrator: DatabaseMigrator","+ schemaSQL: String {static}"],["+ openDefault(): AppDatabase {static}","+ inMemory(): AppDatabase {static}","- seed(db: Database) {static}"])
b+=N("mp","Profile",["id, name, fontName, fontSize,","backgroundHex, opacity,","columns, rows, isDefault"],None,stereo="struct · Record")
b+=N("mt","TokenColor",["id, profileId, tokenKind,","hex, isBold"],None,stereo="struct · Record")
b+=N("mh","HistoryEntry",["id, command, workingDirectory,","exitCode, startedAt,","durationMs, source"],None,stereo="struct · Record")
b+=N("mc","HelpCard",["id, commandName,","summaryUk, examples"],None,stereo="struct · Record")
b+=N("err","RepositoryError",["notFound(String)"],None,stereo="enum",fill=P)
GENB='dir=back, arrowtail=onormal'
REALB='dir=back, arrowtail=onormal, style=dashed'
for c in ["grdb","pr","hr","hcr"]: b+=f'repo -> {c} [{GENB}];\n'
for c,p in [("spr","pr"),("shr","hr"),("shc","hcr")]:
    b+=f'{p} -> {c} [{REALB}]; grdb -> {c} [{REALB}];\n'
b+=f'spr -> mp [{DEP}]; spr -> mt [{DEP}]; shr -> mh [{DEP}]; shc -> mc [{DEP}];\n'
b+=f'spr -> db [{DEP}]; shr -> db [{DEP}]; shc -> db [{DEP}];\n'
b+=f'mp -> mt [{COMP}, xlabel="1 : 1..*", minlen=2, constraint=false];\n'
b+=f'spr -> err [{DEP}];\n'
b+='{rank=same; pr; hr; hcr; grdb;} {rank=same; spr; shr; shc;} {rank=same; mp; mt; mh; mc; db; err;}\n'
render("implementation",b,ns=0.35,rs=0.9)

# ---------- ER ----------
def tbl(name, cols):
    e=html.escape
    r=f'<TR><TD COLSPAN="3" BGCOLOR="#2F5D8A"><FONT COLOR="white"><B>{e(name)}</B></FONT></TD></TR>'
    for k,c,t in cols:
        r+=f'<TR><TD ALIGN="LEFT" PORT="{c}_l">{e(k)}</TD><TD ALIGN="LEFT">{e(c)}</TD><TD ALIGN="LEFT" PORT="{c}_r"><FONT COLOR="#555555">{e(t)}</FONT></TD></TR>'
    return f'{name} [label=<<TABLE BORDER="1" CELLBORDER="1" CELLSPACING="0" CELLPADDING="4" COLOR="#2F3B4A">{r}</TABLE>>];\n'
b=""
b+=tbl("profile",[("PK","id","INTEGER"),("UQ","name","TEXT NOT NULL"),("","font_name","TEXT"),("","font_size","REAL"),("","background_hex","TEXT"),("","opacity","REAL"),("","columns","INTEGER"),("","rows","INTEGER"),("","is_default","INTEGER (0/1)")])
b+=tbl("token_color",[("PK","id","INTEGER"),("FK","profile_id","INTEGER NOT NULL"),("","token_kind","TEXT NOT NULL"),("","hex","TEXT NOT NULL"),("","is_bold","INTEGER (0/1)")])
b+=tbl("history_entry",[("PK","id","INTEGER"),("","command","TEXT NOT NULL"),("","working_directory","TEXT NOT NULL"),("","exit_code","INTEGER NULL"),("IX","started_at","TEXT NOT NULL"),("","duration_ms","INTEGER NULL"),("","source","TEXT NOT NULL")])
b+=tbl("help_card",[("PK","id","INTEGER"),("UQ","command_name","TEXT NOCASE"),("","summary_uk","TEXT NOT NULL"),("","examples","TEXT (JSON)")])
b+='profile:id_r:e -> token_color:profile_id_l:w [dir=both, arrowtail=teetee, arrowhead=crowodot, label="1 : 0..*\\nON DELETE CASCADE"];\n'
b+='{rank=same; profile; history_entry;} {rank=same; token_color; help_card;}\n'
render("er",b,rd="LR",ns=0.5,rs=1.0,sp="true")
