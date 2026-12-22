#!/bin/bash
# Attach to the tmux session "main" (shell + ai-link Radar sidebar on the left), creating it if needed.
# If "main" is already open in another window, this window gets its own session instead, with a view-only
# Radar, so only one full Radar runs (it keeps the phone relay and LAN link alive; two would fight).
#
#   tmux-radar.sh [-L NAME] [-s SESSION] [-w COLS] [-d DIR] [--no-attach] [--auto] [--sidebar S] [-n|--dry-run]
#     -L NAME        tmux server socket name (for testing / isolated servers)
#     -s SESSION     main tmux session name (default: main)
#     -w COLS        Radar sidebar width in columns, 22-60 (default: 32)
#     -d DIR         starting directory (default: $HOME)
#     --no-attach    set up the session and hooks without attaching
#     --auto         for shell startup: do nothing if main is already shown in another window
#     --sidebar S    add a Radar sidebar to session S if it has none (main: full Radar; others: view-only)
#     -n, --dry-run  validate arguments and print the plan without starting tmux
set -euo pipefail

SELF="$0"
while [ -L "$SELF" ]; do
  LINK="$(readlink "$SELF")"
  case "$LINK" in
    /*) SELF="$LINK" ;;
    *) SELF="$(dirname "$SELF")/$LINK" ;;
  esac
done
SELF_ABS="$(cd "$(dirname "$SELF")" && pwd -P)/$(basename "$SELF")"
HERE="$(dirname "$SELF_ABS")"
RADAR="$HERE/radar.mjs"
ROOM="$HERE/room.mjs"

resolve_bin() {
  local env_val="$1" name="$2"
  if [ -n "$env_val" ] && [ -x "$env_val" ]; then
    echo "$env_val"
    return 0
  fi
  local found
  found="$(command -v "$name" 2>/dev/null || true)"
  if [ -n "$found" ] && [ -x "$found" ]; then
    echo "$found"
    return 0
  fi
  local candidate
  for candidate in "/opt/homebrew/bin/$name" "/usr/local/bin/$name" "/usr/bin/$name"; do
    if [ -x "$candidate" ]; then
      echo "$candidate"
      return 0
    fi
  done
  return 1
}

TMUX_BIN="$(resolve_bin "${TMUX_BIN:-}" tmux || true)"
NODE_BIN="$(resolve_bin "${NODE_BIN:-}" node || true)"

SOCK=()
SOCK_NAME=""
SESSION="main"
WIDTH=32
DIR="$HOME"
ATTACH=1
AUTO=0
SIDEBAR=""
DRY=0

while [ $# -gt 0 ]; do
  case "$1" in
    -L) SOCK=(-L "${2:?missing socket name}"); SOCK_NAME="$2"; shift 2 ;;
    -s) SESSION="${2:?missing session name}"; shift 2 ;;
    -w) WIDTH="${2:?missing width}"; shift 2 ;;
    -d) DIR="${2:?missing dir}"; shift 2 ;;
    --no-attach) ATTACH=0; shift ;;
    --auto) AUTO=1; shift ;;
    --sidebar) SIDEBAR="${2:?missing session name}"; shift 2 ;;
    -n|--dry-run) DRY=1; shift ;;
    -h|--help) sed -n '2,14p' "$0"; exit 0 ;;
    *) echo "unknown option: $1" >&2; sed -n '2,14p' "$0" >&2; exit 2 ;;
  esac
done

case "$SESSION" in *[!A-Za-z0-9_-]*|"") echo "invalid session name: $SESSION" >&2; exit 2 ;; esac
case "$WIDTH" in ''|*[!0-9]*) echo "-w must be a number (22-60)" >&2; exit 2 ;; esac
[ "$WIDTH" -ge 22 ] && [ "$WIDTH" -le 60 ] || { echo "-w must be between 22 and 60" >&2; exit 2; }
[ -d "$DIR" ] || { echo "no such folder: $DIR" >&2; exit 2; }
DIR="$(cd "$DIR" && pwd -P)"

if [ "$DRY" = 1 ]; then
  echo "tmux-radar session=$SESSION width=$WIDTH dir=$DIR radar=$RADAR"
  exit 0
fi

[ -n "$TMUX_BIN" ] || { echo "tmux is required (brew install tmux)" >&2; exit 2; }
[ -n "$NODE_BIN" ] || { echo "node is required" >&2; exit 1; }

TMUX_DIR="$(dirname "$TMUX_BIN")"
NODE_DIR="$(dirname "$NODE_BIN")"
PATH_PREFIX="PATH=\"$TMUX_DIR:$NODE_DIR:\$PATH\" "

t() {
  "$TMUX_BIN" ${SOCK[@]+"${SOCK[@]}"} "$@"
}

SOCK_KEY="${SOCK_NAME:-default}"
SOCK_KEY="$(printf '%s' "$SOCK_KEY" | tr -c 'A-Za-z0-9_-' '_')"

add_sidebar() {
  local s="$1" env_prefix=""
  [ -f "$RADAR" ] && [ -x "$NODE_BIN" ] || return 0

  local no_radar_opt no_radar_env
  no_radar_opt="$(t show-options -t "=$s" -v @no_radar 2>/dev/null || true)"
  if [ "$no_radar_opt" = "1" ]; then
    return 0
  fi
  no_radar_env="$(t show-environment -t "=$s" AI_LINK_NO_RADAR 2>/dev/null || true)"
  if [ "$no_radar_env" = "AI_LINK_NO_RADAR=1" ]; then
    return 0
  fi

  local safe_s lock_dir
  safe_s="$(printf '%s' "$s" | tr -c 'A-Za-z0-9_-' '_')"
  lock_dir="${TMPDIR:-/tmp}/ai-link-radar-lock-${UID:-$(id -u)}-${SOCK_KEY}-${safe_s}"

  # Atomic mkdir lock to prevent duplicate Radar panes when launcher + session-created hook race.
  local acquired=0 tries=0
  while [ "$tries" -lt 25 ]; do
    if mkdir "$lock_dir" 2>/dev/null; then
      acquired=1
      break
    fi
    # Clean up stale lock older than 5 seconds.
    if [ -d "$lock_dir" ]; then
      local now mtime
      now="$(date +%s 2>/dev/null || echo 0)"
      mtime="$(stat -f %m "$lock_dir" 2>/dev/null || stat -c %Y "$lock_dir" 2>/dev/null || echo "$now")"
      if [ "$((now - mtime))" -ge 5 ]; then
        rmdir "$lock_dir" 2>/dev/null || true
      fi
    fi
    sleep 0.1
    tries=$((tries + 1))
  done

  if t list-panes -s -t "=$s:" -F '#{pane_title} #{pane_start_command}' 2>/dev/null | grep -q 'radar'; then
    [ "$acquired" = 1 ] && rmdir "$lock_dir" 2>/dev/null || true
    return 0
  fi

  if [ "$s" != "$SESSION" ]; then
    if t list-panes -a -F '#{pane_start_command}' 2>/dev/null | grep 'radar\.mjs' | grep -qv 'RADAR_PASSIVE=1'; then
      env_prefix="RADAR_PASSIVE=1 "
    fi
  fi

  local first
  first="$(t list-panes -t "=$s:" -F '#{pane_id}' 2>/dev/null | head -1)"
  if [ -z "$first" ]; then
    [ "$acquired" = 1 ] && rmdir "$lock_dir" 2>/dev/null || true
    return 0
  fi

  local side
  side="$(t split-window -hb -f -d -t "$first" -l "$WIDTH" -c "$DIR" -P -F '#{pane_id}' "${PATH_PREFIX}${env_prefix}'$NODE_BIN' '$RADAR'" 2>/dev/null || true)"
  if [ -n "$side" ]; then
    t select-pane -t "$side" -T radar 2>/dev/null || true
    # The meeting room starts with the sidebar, as its bottom half (radar key m reuses it).
    local room
    room="$(t split-window -v -d -t "$side" -l 50% -c "$DIR" -P -F '#{pane_id}' "${PATH_PREFIX}'$NODE_BIN' '$ROOM'" 2>/dev/null || true)"
    [ -n "$room" ] && t select-pane -t "$room" -T room 2>/dev/null || true
    t set-option -t "=$s:" mouse on >/dev/null 2>&1 || true
    t set-option -t "=$s:" pane-border-status top >/dev/null 2>&1 || true
    # Default layout: radar + room in the left sidebar, the host and workers in an even grid on the right.
    # Re-tidied whenever a pane is added or closed in this session.
    local tidy="'$NODE_BIN' '$HERE/tmux-tidy.mjs'"
    t run-shell -t "$first" "$tidy '#{session_name}:#{window_index}'" >/dev/null 2>&1 || true
    t set-hook -t "$s" after-split-window "run-shell \"$tidy '#{session_name}:#{window_index}'\"" >/dev/null 2>&1 || true
    t set-hook -t "$s" pane-exited "run-shell \"$tidy '#{session_name}:#{window_index}'\"" >/dev/null 2>&1 || true
  fi

  [ "$acquired" = 1 ] && rmdir "$lock_dir" 2>/dev/null || true
  return 0
}

install_hooks() {
  local sock_arg=""
  if [ -n "$SOCK_NAME" ]; then
    sock_arg=" -L '$SOCK_NAME'"
  fi
  t set-hook -g session-created "run-shell \"'$SELF_ABS'${sock_arg} --sidebar '#{session_name}'\""
  t set-hook -g client-attached "run-shell \"tmux${sock_arg} set-option -t '#{session_name}' destroy-unattached on\""
  # prefix + N names the current pane; the AI session in it takes the name too (link bridge reads @link_name).
  t bind-key N command-prompt -p 'pane name:' "set-option -p @link_name '%%'"
  # Radar's rename button, answered by tmux itself: on a busy Mac Radar took seconds, so typed names were lost.
  t bind-key -T root MouseDown1Pane if-shell -F -t = '#{&&:#{==:#{pane_title},radar},#{==:#{mouse_word},rename}}' "command-prompt -p 'rename #S to:' \"rename-session '%%'\"" 'select-pane -t = ; send-keys -M'
  # Double-click a pane's name to rename that pane (also works with the prefix keys turned off).
  t bind-key -T root DoubleClick1Border select-pane -t = '\;' command-prompt -p 'rename pane #{@link_name} to:' "set-option -p @link_name '%%'"
  # Double-click the session name at the bottom left to rename the session (instant: tmux itself, no Radar needed).
  t bind-key -T root DoubleClick1StatusLeft command-prompt -p 'rename #S to:' "rename-session '%%'"
  t set-option -g pane-border-status top
  t set-option -g pane-border-format ' #{?#{m:*claude*,#{pane_current_command}},#[fg=colour208]#[bold],#{?#{m:[0-9]*.[0-9]*,#{pane_current_command}},#[fg=colour208]#[bold],#{?#{m:*codex*,#{pane_current_command}},#[fg=colour41]#[bold],#{?#{m:*agy*,#{pane_current_command}},#[fg=colour39]#[bold],}}}}#{?@link_name,#{@link_name},#{pane_title}}#[default] #[fg=colour245]#{pane_id}#[default] '
  t set-option -g set-titles on
  # Title: a dot per kind of AI in the window (🟠 Claude, 🟢 Codex, 🔵 agy), then the session name.
  t set-option -g set-titles-string '#{?#{||:#{m:*claude*,#{P:#{pane_current_command} }},#{m:*[0-9].[0-9]*,#{P:#{pane_current_command} }}},🟠,}#{?#{m:*codex*,#{P:#{pane_current_command} }},🟢,}#{?#{m:*agy*,#{P:#{pane_current_command} }},🔵,}#{?#{||:#{m:*[0-9].[0-9]*,#{P:#{pane_current_command} }},#{||:#{m:*claude*,#{P:#{pane_current_command} }},#{||:#{m:*codex*,#{P:#{pane_current_command} }},#{m:*agy*,#{P:#{pane_current_command} }}}}}, ,}#S'
}

if [ -n "$SIDEBAR" ]; then
  add_sidebar "$SIDEBAR"
  exit 0
fi

install_hooks 2>/dev/null || true

if t has-session -t "=$SESSION" 2>/dev/null; then
  if [ -n "$(t list-clients -t "=$SESSION" 2>/dev/null)" ]; then
    if [ "$AUTO" = 1 ]; then
      exit 0
    fi
    if [ "$ATTACH" = 1 ]; then
      exec "$TMUX_BIN" ${SOCK[@]+"${SOCK[@]}"} new-session -c "$PWD"
    fi
    exit 0
  fi
else
  main_pane="$(t new-session -d -s "$SESSION" -x 220 -y 60 -c "$DIR" -P -F '#{pane_id}')"
  add_sidebar "$SESSION"
  t select-pane -t "$main_pane" >/dev/null 2>&1 || true
fi

install_hooks
add_sidebar "$SESSION"
if [ "$ATTACH" = 1 ]; then
  exec "$TMUX_BIN" ${SOCK[@]+"${SOCK[@]}"} attach -t "=$SESSION"
fi
exit 0
