#!/usr/bin/env python3
"""Clean terminal tab names: a coloured dot for the AI, then a short name.
  🟠 Claude   🟢 Codex   🔵 agy

  ai-tab-title.py set <claude|codex|agy> [name]   name this tab now (default: the folder)
  ai-tab-title.py clear                           back to the folder name, for when the AI exits
  ai-tab-title.py claude   status line JSON on stdin: names the tab after the session
  ai-tab-title.py agy      title JSON on stdin, prints the title (agy settings.json "title" command)

Inside tmux the session name is the title (set-titles-string), so set, clear and claude do nothing there.
"""
import json, os, subprocess, sys

DOTS = {"claude": "🟠", "codex": "🟢", "agy": "🔵"}
LABELS = {"claude": "Claude", "codex": "Codex", "agy": "agy"}
MAX = 32


def clean(text):
    text = "".join(c if c.isprintable() else " " for c in str(text or ""))
    text = " ".join(text.split())
    return text if len(text) <= MAX else text[: MAX - 1].rstrip() + "…"


def folder(path=None):
    path = path or os.getcwd()
    return "" if os.path.realpath(path) == os.path.realpath(os.path.expanduser("~")) else clean(os.path.basename(path))


def title(cli, name="", path=None):
    name = clean(name)
    if not name:
        place = folder(path)
        name = LABELS[cli] + (f" · {place}" if place else "")
    return f"{DOTS[cli]} {name}"


def find_tty():
    """The terminal of this process or its nearest ancestor (a status line command has none of its own)."""
    pid = os.getpid()
    for _ in range(8):
        out = subprocess.run(["ps", "-o", "ppid=,tty=", "-p", str(pid)], capture_output=True, text=True).stdout.split()
        if len(out) < 2:
            return None
        if out[1] not in ("??", "?", "-"):
            return "/dev/" + out[1]
        pid = int(out[0])
        if pid <= 1:
            return None
    return None


def write(text):
    if os.environ.get("TMUX"):
        return
    path = os.environ.get("AI_TAB_TTY") or find_tty()
    if path:
        with open(path, "a", encoding="utf-8") as f:
            f.write(f"\033]0;{text}\007")


def payload():
    try:
        data = json.load(sys.stdin)
        return data if isinstance(data, dict) else {}
    except ValueError:
        return {}


def main(args):
    mode = args[0] if args else ""
    if mode == "set" and len(args) > 1 and args[1] in DOTS:
        write(title(args[1], " ".join(args[2:])))
    elif mode == "clear":
        write(folder() or "Terminal")
    elif mode == "claude":
        d = payload()
        write(title("claude", d.get("session_name"), (d.get("workspace") or {}).get("current_dir")))
    elif mode == "agy":
        d = payload()
        # In tmux this becomes the pane title, which other scripts read: keep it to the plain CLI name.
        path = (d.get("workspace") or {}).get("current_dir") or d.get("cwd")
        print("agy" if os.environ.get("TMUX") else title("agy", d.get("conversation_title"), path))
    else:
        print(__doc__, file=sys.stderr)
        return 2
    return 0


if __name__ == "__main__":
    try:
        sys.exit(main(sys.argv[1:]))
    except OSError:
        sys.exit(0)  # a tab name is never worth breaking the AI over
