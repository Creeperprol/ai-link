# AI Link

*(plugin id: `ai-link`)* A Claude Code plugin that links several Claude Code sessions on one machine. For other CLIs (Codex, Qwen, Antigravity) use the [`link-bridge/`](link-bridge/) MCP server in this repo, which is the other half of AI Link. One-shot helpers there let Claude use Antigravity (`agy-worker.sh`) and Codex (`codex-agent.sh`) as agents; they always open a visible window, never run headless.

- `/sessions`, `/tell <name> <msg>`, `/tellall <msg>`: list and message other sessions
- The `share` skill (open Claude/agy/Codex workers and share tasks across them) is bundled too and installable into agy and Codex with `link-bridge/install-skill.sh share`.
- The `multi-window` skill is bundled (`skills/multi-window`, loads as `ai-link:multi-window`). Loading it makes the session a host automatically (a `skill.prompt` hook), unless it is a worker holding a task. Several sessions can host at once: `/host` in another window adds it beside the running host, `/host off` stops only that one, and `assign all` / `auto` never picks another host
- `/host`: make a session the host; `/assign <name|auto|all> <task>` hands out work (`auto` picks the least-loaded worker), results come back to `/board`
- The host's model is told how to run workers (contract first, even sizing, verify reports); a worker holding a task works silently and reports with its context size
- `/spawn [dir] [--model <name>] [--difficulty easy|medium|hard] [--limit <n>] [-- task]`: open a new Terminal.app window running `claude` (host only, macOS). With a task the worker starts on it at once (no join, rename or assign step), silent, and the board binds the task to whoever reports it. `--model` runs the worker on a cheaper model; workers get a 100k auto-compact window and start lean (`--strict-mcp-config --disable-slash-commands`, about 15% cheaper and 32% faster than the full environment in a measured run; the tool's `lean: false` restores the full environment). The tool takes `task`, `model`, `difficulty` and `limit` too. `--difficulty easy|medium|hard` picks haiku, sonnet or opus (an explicit `--model` wins). There is no built-in worker cap: `--limit N` (the `limit` field) caps the workers one task may have at once (running in that folder plus windows opened in the last 15 s that have not joined), set per task by the person; the `maxWorkers` plugin option is an optional hard ceiling
- `spawn` reads `~/.claude.json` first and refuses a folder Claude Code does not trust yet (a window there would hang on the trust prompt); it only reads, never changes trust
- Side pane ("Sessions"): a left-side **SESSION PICKER** column grouping **claude**, **codex**, and **agy** sessions with one-click (and `1`–`9` hotkey) **Switch to** buttons plus a **Left sidebar** button (`/picker`) to open the standalone left-edge sidebar window; alongside peers, tasks, messages, and this session's subagents (**View** / **Back to main**)
- The pane's AGENTS section groups the agent CLIs running on this machine: **claude** (the other Claude windows; this session is shown in the pane header), **agy** (Antigravity) and **codex**, always listed (shown as "none" when not running), plus any other CLI, such as qwen, that is running. Non-Claude CLIs come from the link-bridge registry (`~/.ai-link/peers`), so they appear once they have the `link` MCP server loaded; entries whose process has died or that have been quiet for 60 s are dropped. One open window can leave several bridge servers (Codex starts one per conversation and its daemon keeps old ones alive), so the pane shows one row per CLI and folder, the youngest, and never more rows than there are open windows of that CLI; each row is matched to its window's terminal (by folder), and the SWITCH SESSION buttons cover every row that has one, Claude, Codex and agy alike, raising that Terminal.app window (processes with a terminal; if that count is unknown it only dedupes by folder). The pane redraws itself every 5 seconds, so a CLI that starts or stops shows up without any event (the timer starts with the session, or on the pane's first draw after a hot reload). Below the groups, "subagents" lists this session's own subagents with their View buttons.
- `/run <session|all> /cost`: host runs a slash command in a worker. Only session settings are allowed (compact, clear, cost: commands that open no dialog); the worker obeys only the registered host
- Model tools: `assign`, `report`, `rename`, `command`, `peers`, `spawn`

Pair it with [session-usage](https://github.com/Creeperprol/session-usage) for the usage side pane.

**Picker:** [`PICKER.md`](PICKER.md) shows how to open the session picker, read it, its keys, and how to script it.

**New to tmux?** [`TMUX.md`](TMUX.md) shows how to run your AI sessions in tmux so other sessions can type into them and the AI Remote phone app can show them live: install, keys, workspaces, phone setup, stopping sessions and troubleshooting.

`/spawn` opens a Terminal.app window on macOS and, on Windows, a Windows Terminal tab (a plain PowerShell window when Windows Terminal is not installed); Switch to raises the session's window on both (on Windows by window pid, so tabs of one Windows Terminal window cannot be told apart). The Windows paths are untested; see `link-bridge/README.md`. Load it as a Claude Code mod from this folder.

## Install / Quick start

**macOS / Linux:**

```sh
git clone https://github.com/Creeperprol/ai-link.git ~/.claude/mods/ai-link
~/.claude/mods/ai-link/install.sh
```

`install.sh` links `tmux-radar` into `~/.local/bin`, configures `~/.tmux.conf` (the bottom bar, the menus and a Radar sidebar in every new session), sets Terminal.app / iTerm2 to start in tmux with Radar (skip once with `NO_TMUX=1`, or opt out with `--no-autostart`), registers the `link` MCP server in Claude Code / Codex / agy, and installs the `share` skill. Supports `--dry-run`, `--no-start`, and `--uninstall`.

**Windows:** see [`link-bridge/windows-setup.ps1`](link-bridge/windows-setup.ps1).

## The tmux menus

In tmux everything is one click away: **✦ Menu** at the bottom left and **≡** on every pane. Answer waiting AIs, watch all of them live, nap one to free its memory and wake it with its chat, search every chat you ever had, send messages later, save and undo a folder, bring your whole setup back after a restart. The list is in [`TMUX.md`](TMUX.md#6-the-menus-the-bottom-bar-and-what-they-can-do).

## Commands and tools

| Slash command | Model tool | What it does |
| --- | --- | --- |
| `/sessions` | `peers` | List the other sessions |
| `/tell <name> <msg>`, `/tellall <msg>` | | Message one session, or all of them |
| `/host` | | Make this session the host |
| `/assign <name\|auto\|all> <task>` | `assign` | Host hands a task to a worker |
| `/board`, `/board clear` | `report` | Results come back here (`clear` empties the board and messages); a worker calls `report` when done |
| `/spawn [dir] [-- task]` | `spawn` | Open a new Terminal.app window running `claude` (host only) |
| `/run <session\|all> /<command>` | `command` | Host runs a slash command in a worker |
| `/setname <session> <new name>` | `rename` | Host renames a worker |
| `/link` | | Open the Sessions side pane |
| `/picker` | | Open the standalone left-side session picker window for Claude, Codex and agy |

`/run` and `command` accept only: compact, clear, cost (commands that open a picker, like /model, would leave the worker stuck on a dialog). Only the registered host may send them.

## Development

Run the tests with:

```
claude plugin test <this folder>
```

It runs every `*.test.ts` and `*.test.tsx` in the folder, each file in its own child process. Each line is `(pass)` or `(fail)` with a test name and time; the tail shows `N pass`, `N fail` and the number of tests run. The exit code is 1 if any test fails.

## Safety

- A worker obeys task, rename and command messages only from the registered host.
- Commands are limited to the allowlist above: commands that open no dialog, nothing that runs code, edits files or changes permissions.
- Destructive commands are refused while a task is unfinished.

## link-bridge (the cross-CLI half)

[`link-bridge/`](link-bridge/) is a dependency-free MCP server (Node 18+) that lets Claude Code, Codex, Qwen Code and the Antigravity CLI (`agy`) find each other, message each other and hand out work, plus one-shot helpers for using `agy` and Codex as agents. It does not need this plugin and this plugin does not need it; they keep separate registries. The bridge also pushes: it types each message, task or result into the target's tmux pane or Terminal.app tab, and keeps it in `link_inbox` when it cannot. Inside tmux, `link_peers` also lists AI sessions in other panes of the same window that have not joined yet.

```
claude mcp add link --scope user -e LINK_CLI=claude -- node /path/to/ai-link/link-bridge/server.mjs
agy mcp add --env LINK_CLI=agy link "$(command -v node)" /path/to/ai-link/link-bridge/server.mjs
```

See [`link-bridge/README.md`](link-bridge/README.md) for the tools, the Antigravity and Codex notes (permissions, folder trust, quota) and the helpers `agy-worker.sh`, `agy-image.sh`, `codex-agent.sh`, `link-grid.sh` (up to 8 workers in one tmux window), `big-grid.sh`, `lan.mjs`, which links the sessions of two or more machines on the same Wi-Fi, and `listen.mjs`, a hook that makes sessions read their messages by themselves where nothing can type into the window (Windows). Its tests: `node --test link-bridge/test.mjs link-bridge/test-extras.mjs`.

## Session names

A session is named `<cli>-<id>` by default: `claude-ab12` here, `codex-4061` and `agy-95e0` from the bridge, so every CLI reads alike in the pane. The folder is not part of the name (the pane shows it beside the name), so a user name or a project path never ends up in one. A name you set (`/rename`, `/setname`) is kept. Windows that were already running keep their old names until restarted.
