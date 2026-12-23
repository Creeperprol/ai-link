#!/bin/bash
# One-shot macOS / Linux installer for AI Link so a fresh clone starts with the Radar sidebar out of the box.
# Installs `tmux-radar`, configures tmux to add Radar to new sessions, optionally enables Terminal auto-start,
# registers the `link` MCP server in Claude Code / Codex / agy, and installs the `share` skill.
#
#   install.sh [-n|--dry-run] [--no-start] [--no-autostart] [--skip-mcp] [--uninstall]
#     -n, --dry-run    print every planned action without modifying files or starting tmux
#     --no-start       install everything, do not start or attach tmux at the end
#     --no-autostart   do not add Terminal startup snippet to ~/.zshrc or ~/.bashrc
#     --skip-mcp       skip registering the link MCP server in claude / codex / agy
#     --uninstall      remove managed ai-link radar blocks and ~/.local/bin/tmux-radar symlink
set -euo pipefail

REPO="$(cd "$(dirname "$0")" && pwd -P)"
BRIDGE="$REPO/link-bridge"
RADAR_SH="$BRIDGE/tmux-radar.sh"
SERVER="$BRIDGE/server.mjs"

DRY=0
NO_START=0
NO_AUTOSTART=0
SKIP_MCP=0
UNINSTALL=0

while [ $# -gt 0 ]; do
  case "$1" in
    -n|--dry-run) DRY=1; shift ;;
    --no-start) NO_START=1; shift ;;
    --no-autostart) NO_AUTOSTART=1; shift ;;
    --skip-mcp) SKIP_MCP=1; shift ;;
    --uninstall) UNINSTALL=1; shift ;;
    -h|--help) sed -n '2,12p' "$0"; exit 0 ;;
    *) echo "unknown option: $1" >&2; sed -n '2,12p' "$0" >&2; exit 2 ;;
  esac
done

MARKER_START="# >>> ai-link radar >>>"
MARKER_END="# <<< ai-link radar <<<"

step() { printf '==> %s\n' "$1"; }
note() { printf '    %s\n' "$1"; }

upsert_block() {
  local file="$1" block="$2" skip_if_unmanaged="${3:-0}"
  if [ "$DRY" = 1 ]; then
    note "[dry-run] update $file"
    return 0
  fi
  mkdir -p "$(dirname "$file")"
  if [ -f "$file" ]; then
    if grep -Fq "$MARKER_START" "$file"; then
      local tmp
      tmp="$(mktemp "${file}.tmp.XXXXXX")"
      BLOCK="$block" awk -v s="$MARKER_START" -v e="$MARKER_END" '
        $0 == s { print ENVIRON["BLOCK"]; skip = 1; next }
        $0 == e { skip = 0; next }
        !skip { print }
      ' "$file" > "$tmp"
      mv "$tmp" "$file"
      note "updated $file"
      return 0
    fi
    if [ "$skip_if_unmanaged" = 1 ] && grep -Eq '(^|[[:space:]])tmux-radar([[:space:]]|$)' "$file"; then
      note "skip $file (already references tmux-radar)"
      return 0
    fi
  fi
  local tmp
  tmp="$(mktemp "${file}.tmp.XXXXXX")"
  if [ -f "$file" ]; then
    cat "$file" > "$tmp"
    # Ensure trailing newline before appending block.
    if [ -s "$file" ] && [ "$(tail -c 1 "$file" | wc -l | tr -d ' ')" = "0" ]; then
      printf '\n' >> "$tmp"
    fi
    printf '\n' >> "$tmp"
  fi
  printf '%s\n' "$block" >> "$tmp"
  mv "$tmp" "$file"
  note "updated $file"
}

remove_block() {
  local file="$1"
  [ -f "$file" ] || return 0
  if ! grep -Fq "$MARKER_START" "$file"; then
    return 0
  fi
  if [ "$DRY" = 1 ]; then
    note "[dry-run] remove managed block from $file"
    return 0
  fi
  local tmp
  tmp="$(mktemp "${file}.tmp.XXXXXX")"
  awk -v s="$MARKER_START" -v e="$MARKER_END" '
    $0 == s { skip = 1; next }
    $0 == e { skip = 0; next }
    !skip { print }
  ' "$file" > "$tmp"
  mv "$tmp" "$file"
  note "removed managed block from $file"
}

LOCAL_BIN="$HOME/.local/bin"
TARGET_LINK="$LOCAL_BIN/tmux-radar"
PICKER_SH="$BRIDGE/picker.sh"
PICKER_LINK="$LOCAL_BIN/picker"
AI_SH="$BRIDGE/ai"
AI_LINK="$LOCAL_BIN/ai"

if [ "$UNINSTALL" = 1 ]; then
  step "Uninstalling AI Link Radar hooks"
  remove_block "$HOME/.zshrc"
  remove_block "$HOME/.bashrc"
  remove_block "$HOME/.tmux.conf"
  if [ -L "$TARGET_LINK" ]; then
    link_dest="$(readlink "$TARGET_LINK" || true)"
    if [ "$link_dest" = "$RADAR_SH" ]; then
      if [ "$DRY" = 1 ]; then
        note "[dry-run] remove symlink $TARGET_LINK"
      else
        rm -f "$TARGET_LINK"
        note "removed $TARGET_LINK"
      fi
    else
      note "skip $TARGET_LINK (points to $link_dest)"
    fi
  fi
  if [ -L "$PICKER_LINK" ] && [ "$(readlink "$PICKER_LINK" || true)" = "$PICKER_SH" ]; then
    if [ "$DRY" = 1 ]; then note "[dry-run] remove symlink $PICKER_LINK"; else rm -f "$PICKER_LINK"; note "removed $PICKER_LINK"; fi
  fi
  if [ -L "$AI_LINK" ] && [ "$(readlink "$AI_LINK" || true)" = "$AI_SH" ]; then
    if [ "$DRY" = 1 ]; then note "[dry-run] remove symlink $AI_LINK"; else rm -f "$AI_LINK"; note "removed $AI_LINK"; fi
  fi
  exit 0
fi

step "Checking dependencies"
NODE_BIN="$(command -v node || true)"
TMUX_BIN="$(command -v tmux || true)"
[ -n "$NODE_BIN" ] || note "warning: node not found (install Node 18+: brew install node)"
[ -n "$TMUX_BIN" ] || note "warning: tmux not found (install tmux: brew install tmux)"

step "Installing tmux-radar command"
if [ "$DRY" = 1 ]; then
  note "[dry-run] chmod +x $RADAR_SH"
  note "[dry-run] symlink $TARGET_LINK -> $RADAR_SH"
  note "[dry-run] symlink $PICKER_LINK -> $PICKER_SH"
  note "[dry-run] symlink $AI_LINK -> $AI_SH"
else
  chmod +x "$RADAR_SH"
  mkdir -p "$LOCAL_BIN"
  if [ -e "$TARGET_LINK" ] && [ ! -L "$TARGET_LINK" ]; then
    mv "$TARGET_LINK" "${TARGET_LINK}.bak"
    note "backed up existing $TARGET_LINK to ${TARGET_LINK}.bak"
  fi
  ln -sf "$RADAR_SH" "$TARGET_LINK"
  note "linked $TARGET_LINK -> $RADAR_SH"
  chmod +x "$PICKER_SH" 2>/dev/null || true
  ln -sf "$PICKER_SH" "$PICKER_LINK"
  note "linked $PICKER_LINK -> $PICKER_SH"
  # `ai` is a short name another program may already have: then the menus still work, only the command is left out.
  chmod +x "$AI_SH" "$BRIDGE/nap-card.sh" 2>/dev/null || true
  if [ -e "$AI_LINK" ] && [ "$(readlink "$AI_LINK" || true)" != "$AI_SH" ]; then
    note "skip $AI_LINK (another program has that name)"
  else
    ln -sf "$AI_SH" "$AI_LINK"
    note "linked $AI_LINK -> $AI_SH"
  fi
fi

step "Configuring tmux (~/.tmux.conf)"
TMUX_BLOCK="$MARKER_START
source-file '$BRIDGE/ai-link.conf'
set-hook -g session-created \"run-shell \\\"'$RADAR_SH' --sidebar '#{session_name}'\\\"\"
$MARKER_END"
upsert_block "$HOME/.tmux.conf" "$TMUX_BLOCK" 0

if [ "$NO_AUTOSTART" = 0 ]; then
  step "Configuring Terminal auto-start"
  ZSH_BLOCK="$MARKER_START
export PATH=\"\$HOME/.local/bin:\$PATH\"
if [[ -o interactive && -z \"\$TMUX\" && -z \"\$NO_TMUX\" && ( \"\$TERM_PROGRAM\" == \"Apple_Terminal\" || \"\$TERM_PROGRAM\" == \"iTerm.app\" ) ]]; then
  tmux-radar --auto
fi
$MARKER_END"
  BASH_BLOCK="$MARKER_START
export PATH=\"\$HOME/.local/bin:\$PATH\"
if [[ \$- == *i* && -z \"\$TMUX\" && -z \"\$NO_TMUX\" && ( \"\$TERM_PROGRAM\" == \"Apple_Terminal\" || \"\$TERM_PROGRAM\" == \"iTerm.app\" ) ]]; then
  tmux-radar --auto
fi
$MARKER_END"

  if [ "$(uname -s)" = "Darwin" ] || [ "${SHELL##*/}" = "zsh" ] || [ -f "$HOME/.zshrc" ]; then
    upsert_block "$HOME/.zshrc" "$ZSH_BLOCK" 1
  fi
  if [ "${SHELL##*/}" = "bash" ] || { [ "$(uname -s)" != "Darwin" ] && [ -f "$HOME/.bashrc" ] && [ "${SHELL##*/}" != "zsh" ]; }; then
    upsert_block "$HOME/.bashrc" "$BASH_BLOCK" 1
  fi
fi

if [ "$SKIP_MCP" = 0 ]; then
  step "Registering link MCP server"
  if [ -n "$NODE_BIN" ]; then
    if command -v claude >/dev/null 2>&1; then
      if [ "$DRY" = 1 ]; then
        note "[dry-run] claude mcp add link --scope user -e LINK_CLI=claude -- $NODE_BIN $SERVER"
      else
        claude mcp remove link --scope user >/dev/null 2>&1 || true
        claude mcp add link --scope user -e LINK_CLI=claude -- "$NODE_BIN" "$SERVER" >/dev/null 2>&1 || note "warning: failed to register link MCP in claude"
        note "registered in claude"
      fi
    fi
    if command -v codex >/dev/null 2>&1; then
      if [ "$DRY" = 1 ]; then
        note "[dry-run] codex mcp add link --env LINK_CLI=codex -- $NODE_BIN $SERVER"
      else
        codex mcp add link --env LINK_CLI=codex -- "$NODE_BIN" "$SERVER" >/dev/null 2>&1 || note "warning: failed to register link MCP in codex"
        note "registered in codex"
      fi
    fi
    if command -v agy >/dev/null 2>&1; then
      if [ "$DRY" = 1 ]; then
        note "[dry-run] agy mcp add --env LINK_CLI=agy link $NODE_BIN $SERVER"
      else
        agy mcp add --env LINK_CLI=agy link "$NODE_BIN" "$SERVER" >/dev/null 2>&1 || note "warning: failed to register link MCP in agy"
        note "registered in agy"
      fi
    fi
  else
    note "skip MCP registration (node not found)"
  fi
fi

step "Installing share skill"
if [ "$DRY" = 1 ]; then
  note "[dry-run] $BRIDGE/install-skill.sh share"
else
  "$BRIDGE/install-skill.sh" share >/dev/null 2>&1 || note "note: no skill directories found to install share"
fi

if [ -d "$HOME/.claude" ] && [ ! -e "$HOME/.claude/mods/ai-link" ] && [ "$REPO" != "$HOME/.claude/mods/ai-link" ]; then
  step "Linking Claude Code mod"
  if [ "$DRY" = 1 ]; then
    note "[dry-run] symlink $HOME/.claude/mods/ai-link -> $REPO"
  else
    mkdir -p "$HOME/.claude/mods"
    ln -s "$REPO" "$HOME/.claude/mods/ai-link"
    note "linked $HOME/.claude/mods/ai-link -> $REPO"
  fi
fi

if [ "$NO_START" = 0 ] && [ "$DRY" = 0 ] && [ -n "$TMUX_BIN" ] && [ -n "$NODE_BIN" ]; then
  step "Starting Radar"
  if [ -n "${TMUX:-}" ] || [ ! -t 0 ] || [ ! -t 1 ]; then
    "$RADAR_SH" --no-attach
    note "Radar ready in tmux session 'main'. Attach: tmux-radar"
  else
    exec "$RADAR_SH"
  fi
fi
