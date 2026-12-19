# Second Computer Setup (Two Macs, One iPhone)

AI Link's cloud relay supports multiple machines simultaneously, each keyed by its unique `mid` (`~/.ai-link/lan-id`, or optional `mid` in `~/.ai-link/cloud.json`).

## 1. Relay config (same URL & key on both Macs)

On the **second Mac**, create `~/.ai-link/cloud.json` with the exact same `url` and `key` as your first Mac:

```json
{
  "url": "https://<your-worker>.workers.dev",
  "key": "<same-relay-key>"
}
```

Optionally pin a custom machine ID by adding `"mid": "mac-mini"` (otherwise `~/.ai-link/lan-id` is used, falling back to `os.hostname()`).

## 2. Start the cloud agent on the second Mac

Make sure `~/.ai-link/lan-id` is different from the first Mac's ID (it is auto-generated per machine; verify with `cat ~/.ai-link/lan-id`), then run:

```bash
node ~/.claude/mods/ai-link/link-bridge/cloud-agent.mjs
```

It should print:

```text
link cloud-agent: <hostname> (<mid>) -> https://<your-worker>.workers.dev
```

## 3. Verify on the relay & iPhone

- `GET /api/machines` (with `Authorization: Bearer <key>`) lists both machines:
  `[{"mid":"...","machine":"...","online":true,"peerCount":...}, ...]`
- `GET /api/status?machine=<mid>` returns that specific machine's status.
- With no `machine` query param, the relay falls back to the most recently seen online machine (back-compatible with single-machine clients).
- On the iPhone app, when more than one machine is returned by `/api/machines`, the **MAC · name** picker chip appears in the home header to switch between machines. Every action route (`/api/prompt`, `/api/nudge/:id`, `/api/spawn`, `/api/pane/:id`, `/api/team`, `/api/file/*`, `/api/studio`, `/api/boss`, `/api/room`, `/api/task`) accepts `machine=<mid>` in the query string or JSON body and queues the command for that machine only.
- Machines silent for more than 10 minutes are automatically pruned from the relay.
