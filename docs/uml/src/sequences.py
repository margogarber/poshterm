# Діаграми послідовностей PoshTerm (ЛР3). Запуск: python3 docs/uml/src/sequences.py
import os
import matplotlib; matplotlib.use("Agg")
import matplotlib.pyplot as plt
from matplotlib.patches import FancyBboxPatch, Rectangle, Polygon

plt.rcParams["font.family"] = "DejaVu Sans"
HERE = os.path.dirname(os.path.abspath(__file__))
ROW, SELF_ROW = 0.62, 0.95


def actor(ax, x, y, name):
    k = dict(color="black", lw=1.6, zorder=5)
    ax.add_patch(plt.Circle((x, y + 0.42), 0.13, fill=False, **k))
    ax.plot([x, x], [y + 0.29, y - 0.05], **k)
    ax.plot([x - 0.22, x + 0.22], [y + 0.18, y + 0.18], **k)
    ax.plot([x, x - 0.18], [y - 0.05, y - 0.32], **k)
    ax.plot([x, x + 0.18], [y - 0.05, y - 0.32], **k)
    ax.text(x, y - 0.42, name, ha="center", va="top", fontsize=10)


def draw(filename, parts, steps, spacing=2.6):
    xs = {key: i * spacing for i, (key, _, _) in enumerate(parts)}
    # висота
    h = 0.0
    for s in steps:
        h += SELF_ROW if s[0] == "self" else (0.75 if s[0] == "frag" else (0.35 if s[0] == "end" else ROW))
    top, bottom = 0.0, -(h + 1.2)
    width = (len(parts) - 1) * spacing
    fig, ax = plt.subplots(figsize=(1.05 * (width + 2.6), 0.62 * (top - bottom + 1.6)))
    ax.set_xlim(-1.3, width + 1.3); ax.set_ylim(bottom - 0.3, 1.25); ax.axis("off")

    for key, label, kind in parts:
        x = xs[key]
        if kind == "actor":
            actor(ax, x, 0.55, label)
        else:
            w = max(1.7, 0.105 * max(len(t) for t in label.split("\n")) + 0.4)
            ax.add_patch(FancyBboxPatch((x - w / 2, 0.15), w, 0.85, boxstyle="round,pad=0,rounding_size=0.06",
                                        fc="#F3F7FC", ec="#2F3B4A", lw=1.3, zorder=4))
            ax.text(x, 0.575, label, ha="center", va="center", fontsize=9.5, zorder=5, linespacing=1.2)
        ax.plot([x, x], [0.12 if kind != "actor" else -0.05, bottom], color="#7A8595", lw=1, ls=(0, (4, 3)), zorder=1)

    y = -0.8
    n = 0
    frames = []
    for s in steps:
        kind = s[0]
        if kind in ("msg", "ret", "async"):
            _, a, b, text = s
            n += 1
            x1, x2 = xs[a], xs[b]
            style = dict(sync=("-", "-|>", "black"), ret=((0, (5, 3)), "->", "#333"),
                         async_=("-", "->", "black"))[{"msg": "sync", "ret": "ret", "async": "async_"}[kind]]
            ax.annotate("", xy=(x2, y), xytext=(x1, y),
                        arrowprops=dict(arrowstyle=style[1], ls=style[0], color=style[2], lw=1.2,
                                        mutation_scale=13, shrinkA=0, shrinkB=0), zorder=3)
            ax.text((x1 + x2) / 2, y + 0.07, f"{n}. {text}", ha="center", va="bottom", fontsize=8.8,
                    bbox=dict(fc="white", ec="none", pad=0.4, alpha=0.9), zorder=4)
            y -= ROW
        elif kind == "self":
            _, a, text = s
            n += 1
            x = xs[a]
            ax.plot([x, x + 0.45, x + 0.45], [y + 0.1, y + 0.1, y - 0.35], color="black", lw=1.2, zorder=3)
            ax.annotate("", xy=(x, y - 0.35), xytext=(x + 0.45, y - 0.35),
                        arrowprops=dict(arrowstyle="-|>", color="black", lw=1.2, mutation_scale=12,
                                        shrinkA=0, shrinkB=0), zorder=3)
            ax.text(x + 0.55, y - 0.12, f"{n}. {text}", ha="left", va="center", fontsize=8.8,
                    bbox=dict(fc="white", ec="none", pad=0.4, alpha=0.9), zorder=4)
            y -= SELF_ROW
        elif kind == "frag":
            _, op, cond, a, b = s
            frames.append((op, cond, xs[a] - 1.05, xs[b] + 1.05, y + 0.12))
            y -= 0.75
        elif kind == "end":
            op, cond, x1, x2, y0 = frames.pop()
            y1 = y + 0.2
            ax.add_patch(Rectangle((x1, y1), x2 - x1, y0 - y1, fill=False, ec="#2F3B4A", lw=1.2, zorder=2))
            tw = 0.16 * len(op) + 0.35
            ax.add_patch(Polygon([(x1, y0), (x1 + tw, y0), (x1 + tw, y0 - 0.22), (x1 + tw - 0.12, y0 - 0.34),
                                  (x1, y0 - 0.34)], fc="#EEF4FB", ec="#2F3B4A", lw=1.1, zorder=3))
            ax.text(x1 + 0.08, y0 - 0.17, op, fontsize=9, weight="bold", va="center", zorder=4)
            ax.text(x1 + tw + 0.12, y0 - 0.17, f"[{cond}]", fontsize=9, va="center", style="italic", zorder=4)
            y -= 0.35

    path = os.path.join(HERE, "..", filename)
    plt.savefig(path, dpi=170, bbox_inches="tight", facecolor="white")
    plt.close(fig)
    print("saved", os.path.normpath(path))


# 1. Сценарій «Виконати команду PowerShell»
draw("lab3-seq-run.png",
     [("user", "Користувач", "actor"),
      ("view", "TerminalWindowView\n+ PromptField", "obj"),
      ("sess", ":TerminalSession", "obj"),
      ("repo", ":HistoryRepository", "obj"),
      ("proc", ":PwshProcess", "obj"),
      ("pwsh", "pwsh\n(дочірній процес)", "obj"),
      ("out", ":OutputView", "obj")],
     [("msg", "user", "view", "вводить команду, Enter"),
      ("msg", "view", "sess", "run(command)"),
      ("msg", "sess", "repo", "save(&entry)  — INSERT history_entry"),
      ("ret", "repo", "sess", "entry.id"),
      ("self", "sess", "blocks.append(блок), state = .running"),
      ("msg", "sess", "proc", "send(команда + рядок маркера)"),
      ("msg", "proc", "pwsh", "запис у stdin"),
      ("frag", "loop", "поки не прийшов маркер", "sess", "pwsh"),
      ("ret", "pwsh", "proc", "рядок stdout / stderr"),
      ("async", "proc", "sess", "onLine(рядок)  — головна черга"),
      ("async", "sess", "out", "@Published blocks → перемалювати"),
      ("end",),
      ("ret", "pwsh", "proc", "«маркер» True 0 /Users/…/папка"),
      ("async", "proc", "sess", "onLine(маркер)"),
      ("self", "sess", "exitCode, тривалість, нова папка"),
      ("msg", "sess", "repo", "finish(id, exitCode, durationMs)  — UPDATE"),
      ("frag", "opt", "exitCode ≠ 0", "view", "out"),
      ("async", "sess", "out", "блок з червоною позначкою «✗ код N»"),
      ("end",),
      ("async", "sess", "view", "state = .idle → новий промпт «PS ~/папка>»"),
      ("ret", "view", "user", "результат і готовність до вводу")],
     spacing=2.75)

# 2. Сценарій «Змінити кольори синтаксису»
draw("lab3-seq-colors.png",
     [("user", "Користувач", "actor"),
      ("set", ":SettingsView", "obj"),
      ("store", ":ThemeStore", "obj"),
      ("repo", ":ProfileRepository", "obj"),
      ("db", "poshterm.sqlite", "obj"),
      ("term", "TerminalWindowView\n(усі вікна)", "obj")],
     [("msg", "user", "set", "⌘, → вкладка «Кольори»"),
      ("msg", "set", "store", "profile, colors"),
      ("ret", "store", "set", "копія в чернетку (draft)"),
      ("msg", "user", "set", "обирає колір токена (ColorPicker)"),
      ("self", "set", "draftColors[kind].hex = …; перегляд, контраст"),
      ("frag", "opt", "контраст з фоном < 3 : 1", "user", "set"),
      ("ret", "set", "user", "⚠ попередження біля кольору"),
      ("end",),
      ("msg", "user", "set", "«Зберегти»"),
      ("msg", "set", "store", "save(profile, colors)"),
      ("msg", "store", "repo", "save(&profile)"),
      ("msg", "repo", "db", "UPDATE profile"),
      ("frag", "loop", "для кожного TokenKind", "store", "db"),
      ("msg", "store", "repo", "saveColor(&color)"),
      ("msg", "repo", "db", "UPDATE / INSERT token_color"),
      ("end",),
      ("msg", "store", "repo", "defaultProfile(), colors(forProfile:)"),
      ("msg", "repo", "db", "SELECT"),
      ("ret", "db", "repo", "рядки profile, token_color"),
      ("ret", "repo", "store", "Profile, [TokenColor]"),
      ("self", "store", "palette = SyntaxPalette(…), revision += 1"),
      ("async", "store", "term", "@Published → вивід, фон, розмір вікна"),
      ("ret", "set", "user", "«Збережено в БД о 14:05:12»")],
     spacing=2.85)
