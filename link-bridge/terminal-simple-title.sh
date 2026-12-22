#!/bin/bash
# Create and apply a "<profile> Simple" macOS Terminal profile that hides the folder,
# process name, command, tty, and window size text so tab/window titles show only the
# tmux session name (from `set-titles-string '#S'`).
#
#   terminal-simple-title.sh [-n|--dry-run] [--out DIR] [--plist FILE] [-h|--help]
#     -n, --dry-run   write the .terminal profile file into --out DIR and touch nothing else
#     --out DIR       destination directory for the generated .terminal file (dry-run)
#     --plist FILE    read Terminal preferences from FILE instead of defaults export
#     -h, --help      print this usage message
set -euo pipefail

DRY=0
OUT_DIR=""
PLIST_IN=""

while [ $# -gt 0 ]; do
  case "$1" in
    -n|--dry-run) DRY=1; shift ;;
    --out) OUT_DIR="${2:?missing output directory}"; shift 2 ;;
    --plist) PLIST_IN="${2:?missing plist file}"; shift 2 ;;
    -h|--help) sed -n '2,10p' "$0"; exit 0 ;;
    *) echo "unknown option: $1" >&2; sed -n '2,10p' "$0" >&2; exit 2 ;;
  esac
done

if [ "$(uname -s)" != "Darwin" ]; then
  echo "terminal-simple-title.sh: macOS only; nothing to do on $(uname -s)."
  exit 0
fi

if [ "$DRY" = 1 ] && [ -z "$OUT_DIR" ]; then
  echo "--dry-run requires --out DIR" >&2
  exit 2
fi

if [ -n "$PLIST_IN" ] && [ ! -f "$PLIST_IN" ]; then
  echo "plist file not found: $PLIST_IN" >&2
  exit 1
fi

TMPDIR_WORK="$(mktemp -d "${TMPDIR:-/tmp}/terminal-simple-title.XXXXXX")"
cleanup() {
  rm -rf "$TMPDIR_WORK"
}
trap cleanup EXIT

if [ -n "$PLIST_IN" ]; then
  PLIST_FILE="$PLIST_IN"
else
  PLIST_FILE="$TMPDIR_WORK/com.apple.Terminal.plist"
  defaults export com.apple.Terminal "$PLIST_FILE"
fi

DEST_DIR="$TMPDIR_WORK"
if [ "$DRY" = 1 ]; then
  mkdir -p "$OUT_DIR"
  DEST_DIR="$OUT_DIR"
fi

# Inspect default profile and, if it does not already end in " Simple", write "<profile> Simple.terminal".
PY_OUT="$(python3 - "$PLIST_FILE" "$DEST_DIR" <<'PY'
import os, plistlib, sys

plist_path, dest_dir = sys.argv[1], sys.argv[2]
with open(plist_path, "rb") as f:
    data = plistlib.load(f)

default_name = data.get("Default Window Settings")
if not isinstance(default_name, str) or not default_name:
    print("ERROR: missing 'Default Window Settings' in Terminal plist", file=sys.stderr)
    sys.exit(1)

if default_name.endswith(" Simple"):
    print(f"ALREADY_SIMPLE\t{default_name}")
    sys.exit(0)

window_settings = data.get("Window Settings")
if not isinstance(window_settings, dict) or default_name not in window_settings or not isinstance(window_settings[default_name], dict):
    print(f"ERROR: profile '{default_name}' not found in 'Window Settings'", file=sys.stderr)
    sys.exit(1)

new_name = f"{default_name} Simple"
profile = dict(window_settings[default_name])
profile["name"] = new_name
profile["type"] = "Window Settings"

false_keys = [
    "ShowActiveProcessInTitle",
    "ShowActiveProcessArgumentsInTitle",
    "ShowRepresentedURLInTitle",
    "ShowRepresentedURLPathInTitle",
    "ShowDimensionsInTitle",
    "ShowShellCommandInTitle",
    "ShowTTYNameInTitle",
    "ShowWindowSettingsNameInTitle",
    "ShowCommandKeyInTitle",
    "ShowActiveProcessInTabTitle",
    "ShowActiveProcessArgumentsInTabTitle",
    "ShowRepresentedURLInTabTitle",
    "ShowRepresentedURLPathInTabTitle",
    "ShowTTYNameInTabTitle",
    "ShowComponentsWhenTabHasCustomTitle",
]
for k in false_keys:
    profile[k] = False

out_path = os.path.join(dest_dir, f"{new_name}.terminal")
with open(out_path, "wb") as f:
    plistlib.dump(profile, f)

print(f"CREATED\t{new_name}\t{out_path}")
PY
)"

IFS=$'\t' read -r STATUS TARGET_NAME OUT_PATH <<< "$PY_OUT"

if [ "$DRY" = 1 ]; then
  if [ "$STATUS" = "ALREADY_SIMPLE" ]; then
    echo "already-simple: $TARGET_NAME"
  else
    echo "wrote: $OUT_PATH"
  fi
  exit 0
fi

# Collect tmux client ttys so we only touch tabs attached to tmux.
TMUX_TTYS=""
if command -v tmux >/dev/null 2>&1; then
  TMUX_TTYS="$(tmux list-clients -F '#{client_tty}' 2>/dev/null || true)"
fi

has_profile() {
  osascript -e 'on run argv' -e 'tell application "Terminal" to return exists settings set (item 1 of argv)' -e 'end run' "$1" 2>/dev/null | grep -q true
}

# Import only when Terminal does not have the profile yet (a second import would make a duplicate).
if [ "$STATUS" = "CREATED" ] && ! has_profile "$TARGET_NAME"; then
  BEFORE_IDS="$(osascript -e 'tell application "Terminal" to get id of every window' 2>/dev/null || true)"
  open -g "$OUT_PATH"

  FOUND=0
  for _ in $(seq 1 25); do
    if has_profile "$TARGET_NAME"; then
      FOUND=1
      break
    fi
    sleep 0.2
  done
  if [ "$FOUND" != 1 ]; then
    echo "timed out waiting for Terminal to import profile '$TARGET_NAME'" >&2
    exit 1
  fi
  sleep 1

  # Close the one extra window the import opened. A tmux tab reports "not busy" and closing it can end its
  # session, so close nothing unless the earlier windows are known, exactly one window is new, and it is not
  # a tmux client.
  osascript - "$BEFORE_IDS" "$TMUX_TTYS" <<'OSA' >/dev/null 2>&1 || true
on run argv
  if item 1 of argv is "" then return
  set AppleScript's text item delimiters to ", "
  set beforeList to text items of (item 1 of argv)
  set AppleScript's text item delimiters to linefeed
  set ttyList to text items of (item 2 of argv)
  set AppleScript's text item delimiters to ""
  tell application "Terminal"
    set newIds to {}
    repeat with i in (get id of every window)
      if ((contents of i) as text) is not in beforeList then set end of newIds to contents of i
    end repeat
    if (count of newIds) is not 1 then return
    set w to window id (item 1 of newIds)
    if (count of tabs of w) is not 1 then return
    if (tty of tab 1 of w) is in ttyList then return
    if busy of tab 1 of w then return
    close w saving no
  end tell
end run
OSA
fi

# Apply the Simple profile as default/startup (when newly created) and to all tmux client tabs.
osascript - "$TARGET_NAME" "$STATUS" "$TMUX_TTYS" <<'OSA'
on run argv
  set profileName to item 1 of argv
  set statusText to item 2 of argv
  set ttysRaw to item 3 of argv
  tell application "Terminal"
    set targetSet to settings set profileName
    if statusText is "CREATED" then
      set default settings to targetSet
      set startup settings to targetSet
    end if
    if ttysRaw is not "" then
      set AppleScript's text item delimiters to linefeed
      set ttyList to text items of ttysRaw
      repeat with w in (every window)
        repeat with t in (every tab of w)
          try
            if (tty of t) is in ttyList then
              set current settings of t to targetSet
            end if
          end try
        end repeat
      end repeat
    end if
  end tell
end run
OSA

echo "applied: $TARGET_NAME"
