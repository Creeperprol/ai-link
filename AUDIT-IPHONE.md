# AI Link iPhone & Relay Audit

## Top 12 Bugs (Ranked)

1. **Relay secret stored in plaintext UserDefaults** — `ai-remote/AILinkRemote/AILinkClient.swift:10-12,44-48`
   - Fix: Store `apiKey` in Keychain (`SecItemAdd`/`SecItemCopyMatching`) and clear `ailink_api_key` from `UserDefaults`.
2. **Stale `status` & `lastStatusSig` not cleared on disconnect/401/credential change** — `ai-remote/AILinkRemote/AILinkClient.swift:7-12,186-198,214-217`
   - Fix: Reset `status = nil` and `lastStatusSig = 0` on 401 or `serverURL`/`apiKey` change; gate live cards on `isConnected`.
3. **Non-optional `StatusResponse` decode throws & blanks entire UI** — `ai-remote/AILinkRemote/Models.swift:164-177`, `AILinkClient.swift:208`
   - Fix: Make `machine`/`mid`/`httpPort`/`updatedAt` defaultable and use lossy array decoding so one malformed item does not blank the app.
4. **Relay scans `filemeta:` storage on every HTTP request** — `ai-remote/cloud/worker.mjs:81`
   - Fix: Throttle `cleanupExpiredFiles(now)` (e.g. max once per 60s) or move it to Durable Object `alarm()`.
5. **Relay `/api/nudge/:id` and `/api/spawn` accept unvalidated strings** — `ai-remote/cloud/worker.mjs:136-145`
   - Fix: Validate `body.action` against `enter|yes|up|down|esc|ctrl-c` and `body.cli` against `claude|codex|agy` (with optional `:account`).
6. **`statusSignature` strips only the first `"updatedAt"`** — `ai-remote/AILinkRemote/AILinkClient.swift:137-141`
   - Fix: Use `replacingOccurrences(of: #""updatedAt":[0-9.eE+-]+"#, with: "", options: .regularExpression)` so nested `updatedAt` fields don't force full 3s redraws.
7. **Overlapping polling & unguarded `fetchStatus()`** — `ai-remote/AILinkRemote/AILinkClient.swift:61,151-156`, `StudioView.swift:1201-1206`, `LobbyTasksView.swift:372-378`
   - Fix: Guard `fetchStatus()` with `isFetching` and back off polling intervals when `!isConnected`.
8. **Uncancellable `DispatchQueue.main.asyncAfter` state mutations** — `ai-remote/AILinkRemote/BuildingHomeView.swift:70-75,170,1317`, `StudioView.swift:54,151,316,502,517,529`, `PhoneStudioFloor.swift:241,265`
   - Fix: Replace with cancellable `Task { try await Task.sleep(...) }` cancelled on `onDisappear` or re-tap.
9. **`ailink://pair` overwrites credentials without scheme/user check** — `ai-remote/AILinkRemote/AILinkClient.swift:54-62`
   - Fix: Require `https://` (or local RFC1918 LAN IP) and show a confirmation alert before replacing `serverURL`/`apiKey`.
10. **Fixed-width columns clip on narrow iPhones (320-375pt)** — `ai-remote/AILinkRemote/HRUsageView.swift:588-589,613,625`, `BossView.swift:144,149`, `MeetingView.swift:144`
    - Fix: Replace fixed `frame(width: 82/80/120/136/210)` with flexible `maxWidth` / `ViewThatFits` and `minimumScaleFactor(0.85)`.
11. **Temp mascot PNGs accumulate in `temporaryDirectory`** — `ai-remote/AILinkRemote/AILinkClient.swift:1080-1090`
    - Fix: Reuse deterministic `mascot-\(cli).png` paths or purge stale `mascot-*.png` files in `setUp()`.
12. **Relay `/api/pane/:id` fails to match peer for `-chat-last` / `-chat-<n>`** — `ai-remote/cloud/worker.mjs:274`
    - Fix: Strip `-chat-(last|\d+)$` from `m[1]` before `status?.peers?.find(...)` (matching line 98).

## Naming Audit

- **Current state:**
  - Home-screen icon (`CFBundleDisplayName`): `AI Remote` (`ai-remote/AILinkRemote/Info.plist:9-10`).
  - Xcode target / product: `AILinkRemote` (`ai-remote/AILinkRemote.xcodeproj/project.pbxproj:133-135,258-259`).
  - iPhone home header: `AI LINK · OFFICE` (`ai-remote/AILinkRemote/BuildingHomeView.swift:556`).
  - Mac app: `AI Link` (`ai-mac/Sources/AILinkMacApp/AILinkMacApp.swift:39,64`).
  - Docs/Relay: mixed `AI Remote` (`ai-remote/CONTRACT.md:1`) and `AI Link cloud relay` / `AI Remote app` (`ai-remote/cloud/worker.mjs:1-2`).
- **Recommended pair:** Mac = **AI Link**, Phone = **AI Link Remote** (with `CFBundleDisplayName` = `AI Link Remote`, or `Link Remote` if avoiding SpringBoard truncation).
- **Files/lines to update:**
  - `ai-remote/AILinkRemote/Info.plist:10`: `AI Remote` -> `AI Link Remote`
  - `ai-remote/AILinkRemote/BuildingHomeView.swift:556`: `AI LINK · OFFICE` -> `AI LINK REMOTE · HQ`
  - `ai-remote/CONTRACT.md:1`: `AI Remote iPhone app` -> `AI Link Remote iPhone app`
  - `ai-remote/cloud/worker.mjs:1-2`: `AI Remote app` -> `AI Link Remote app`

## Company Feel (<=8 Concrete Changes)

1. `ai-remote/AILinkRemote/SettingsView.swift:17,129` — `"ROOF · LINK"` / `"Connection"` -> `"RECEPTION · PAIRING"` / `"Reception"` (front-desk badge & pairing).
2. `ai-remote/AILinkRemote/LobbyTasksView.swift:84,58,96` — `"Lobby · Reception"` / `"RECENT TASKS"` / `"WHAT SHOULD BE MADE?"` -> `"Operations · Work Orders"` / `"WORK ORDERS"` / `"NEW WORK ORDER"`.
3. `ai-remote/AILinkRemote/HRUsageView.swift:59,481,572` — `"HR · Money Manager"` / `"COMPANY BUDGET"` / `"LEDGER · WHO USED WHAT"` -> `"Payroll & HR"` / `"PAYROLL BUDGET"` / `"PAYROLL LEDGER"`.
4. `ai-remote/AILinkRemote/MeetingView.swift:95,224` — `"Meetings"` / `"CONFERENCE TABLE"` -> `"Boardroom"` / `"BOARDROOM TABLE"`.
5. `ai-remote/AILinkRemote/BossView.swift:64,157` — `"BOSS OFFICE"` / `"BOSS REPORT"` -> `"CEO OFFICE"` / `"EXEC BRIEFING"`.
6. `ai-remote/AILinkRemote/SettingsView.swift:69` — `"TMUX TEAM"` -> `"STAFF ROSTER"`.
7. `ai-remote/AILinkRemote/BuildingHomeView.swift:474,889` — `"NEW SESSION"` -> `"HIRE / OPEN DESK"`.
8. `ai-remote/AILinkRemote/BuildingHomeView.swift:628` — `"SESSION(S) NEED YOU"` -> `"STAFF WAITING ON YOU"`.
