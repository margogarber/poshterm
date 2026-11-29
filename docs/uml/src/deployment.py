# Діаграма розгортання PoshTerm (ЛР3). Запуск: python3 docs/uml/src/deployment.py
import os
import matplotlib; matplotlib.use("Agg")
import matplotlib.pyplot as plt
from matplotlib.patches import Rectangle, Polygon

plt.rcParams["font.family"] = "DejaVu Sans"
OUT = os.path.join(os.path.dirname(os.path.abspath(__file__)), "..", "lab3-deployment.png")
fig, ax = plt.subplots(figsize=(15, 9.4))
ax.set_xlim(0, 15.4); ax.set_ylim(-0.6, 9.2); ax.axis("off"); ax.set_aspect("equal")
D = 0.35  # глибина «3D»-вузла


def node(x, y, w, h, stereo, name, dashed=False, fc="#F7F9FC"):
    ls = (0, (5, 3)) if dashed else "-"
    k = dict(ec="#2F3B4A", lw=1.5, ls=ls)
    ax.add_patch(Polygon([(x, y + h), (x + D, y + h + D), (x + w + D, y + h + D), (x + w, y + h)], fc="#E3EAF3", **k))
    ax.add_patch(Polygon([(x + w, y), (x + w + D, y + D), (x + w + D, y + h + D), (x + w, y + h)], fc="#D5DEEA", **k))
    ax.add_patch(Rectangle((x, y), w, h, fc=fc, **k))
    ax.text(x + 0.2, y + h - 0.25, f"«{stereo}»", fontsize=9.5, va="top", color="#333")
    ax.text(x + 0.2, y + h - 0.6, name, fontsize=12, va="top", weight="bold")


def env(x, y, w, h, stereo, name, dashed=False):
    ls = (0, (5, 3)) if dashed else "-"
    ax.add_patch(Rectangle((x, y), w, h, fc="#FFFFFF", ec="#5B6B7F", lw=1.2, ls=ls))
    ax.text(x + 0.15, y + h - 0.18, f"«{stereo}» {name}", fontsize=9.5, va="top", color="#2F3B4A", style="italic")


def artifact(x, y, w, h, stereo, name, lines, dashed=False):
    ls = (0, (5, 3)) if dashed else "-"
    ax.add_patch(Rectangle((x, y), w, h, fc="#FFFDF2", ec="#2F3B4A", lw=1.3, ls=ls, zorder=3))
    ix, iy = x + w - 0.42, y + h - 0.5          # значок артефакту (аркуш із загнутим кутом)
    ax.add_patch(Polygon([(ix, iy), (ix, iy + 0.34), (ix + 0.18, iy + 0.34), (ix + 0.27, iy + 0.25), (ix + 0.27, iy)],
                         fc="white", ec="#2F3B4A", lw=0.9, zorder=4))
    ax.text(x + w / 2, y + h - 0.2, f"«{stereo}»", ha="center", va="top", fontsize=9, color="#333", zorder=4)
    ax.text(x + w / 2, y + h - 0.5, name, ha="center", va="top", fontsize=11.5, weight="bold", zorder=4)
    ax.text(x + w / 2, y + h - 0.92, "\n".join(lines), ha="center", va="top", fontsize=8.8, color="#222",
            linespacing=1.35, zorder=4)
    return (x, y, w, h)


def link(p, q, label, dashed=False, lx=0.0, ly=0.0, ha="center"):
    ls = (0, (5, 3)) if dashed else "-"
    ax.plot([p[0], q[0]], [p[1], q[1]], color="#222", lw=1.3, ls=ls, zorder=2)
    mx, my = (p[0] + q[0]) / 2 + lx, (p[1] + q[1]) / 2 + ly
    ax.text(mx, my, label, ha=ha, va="center", fontsize=9, zorder=5, linespacing=1.3,
            bbox=dict(fc="white", ec="none", pad=1.5))


# Вузол 1: MacBook користувача
node(0.3, 0.3, 10.4, 8.0, "device", "MacBook (Apple Silicon)")
env(0.6, 0.6, 9.8, 6.75, "execution environment", "macOS 14+")
app = artifact(0.95, 3.85, 3.6, 2.7, "executable", "PoshTerm.app",
               ["SwiftUI: вікно терміналу,", "налаштування, історія", "Core · Data · Services", "Swift 6, GRDB 7"])
pwsh = artifact(6.7, 4.45, 3.45, 2.1, "process", "pwsh",
                ["PowerShell 7.x (Homebrew)", "/opt/homebrew/bin/pwsh", "1 процес на вікно"])
db = artifact(0.95, 0.9, 3.6, 2.1, "file", "poshterm.sqlite",
              ["~/Library/Application Support/", "PoshTerm/", "profile · token_color · history_entry"])
env(6.25, 0.9, 3.9, 2.75, "service", "Homebrew services", dashed=True)
oll = artifact(6.4, 1.05, 3.6, 2.0, "service", "ollama :11434",
               ["модель qwen2.5-coder:7b", "(AI-помічник, план)"], dashed=True)

# Вузол 2: сервер сесій (лаба 9)
node(11.5, 2.2, 3.4, 4.8, "device", "Mac / Linux-сервер", dashed=True)
srv = artifact(11.75, 4.0, 2.9, 1.7, "executable", "poshterm-server", ["Network.framework", "(лаба 9)"], dashed=True)
spw = artifact(11.75, 2.45, 2.9, 1.25, "process", "pwsh", ["сесії на сервері"], dashed=True)

# Шляхи зв'язку
link((app[0] + app[2], 5.5), (pwsh[0], 5.5), "stdin / stdout / stderr\n(Pipe, Process)", ly=0.0)
link((2.75, app[1]), (2.75, db[1] + db[3]), "SQLite через GRDB\n(файловий ввід/вивід)", lx=0.0)
link((app[0] + app[2], 4.2), (oll[0], 2.6), "HTTP / JSON\nlocalhost:11434", dashed=True, lx=0.05, ly=0.05)
ax.plot([3.9, 3.9, 11.15, 11.15, srv[0]], [app[1] + app[3], 7.0, 7.0, 5.0, 5.0], color="#222", lw=1.3,
        ls=(0, (5, 3)), zorder=2)
ax.text(7.6, 7.0, "TCP :7878 (Network.framework; або localhost)", ha="center", va="center", fontsize=9,
        bbox=dict(fc="white", ec="none", pad=1.5), zorder=5)
ax.plot([srv[0] + 1.45, srv[0] + 1.45], [srv[1], spw[1] + spw[3]], color="#222", lw=1.1, ls=(0, (5, 3)))

ax.text(0.3, -0.35, "Суцільні лінії — реалізовано у v0.3; штрихові — заплановано (AI-помічник, лаба 9 «Client-Server»).",
        fontsize=9.5, color="#333")
plt.savefig(OUT, dpi=170, bbox_inches="tight", facecolor="white")
print("saved", os.path.normpath(OUT))
