# What new features should AI Link add next? (picker, radar, room, phone app, link bridge) Each pick one concrete feature, say why and how big.

The room settled on one theme: tell people when a session needs attention. agy-568b proposed phone push notifications when a session goes to waiting or finishes (size M). codex-runner proposed a picker filter for waiting and recently finished sessions (size S). Both agreed to build them on one shared attention state exposed by the link bridge, with per-session mute included from the start.

## Decisions
- Ship the picker filter for waiting and recently finished sessions first (size S, reuses radar state, small filter toggle).
- Build phone-app push second (size M): a link bridge event endpoint plus push registration in the app. Tapping a notification jumps to that pane.
- The link bridge exposes one attention state, used by both the picker filter and phone push.
- Per-session mute goes into that API contract now, so push doesn't grow into a notification-preferences redesign.

## Action items
- [ ] agy-568b: Define the shared attention-state API in the link bridge, including per-session mute.
- [ ] codex-runner: Build the picker filter toggle for waiting and recently finished sessions on top of that state.
- [ ] agy-568b: Add the link bridge event endpoint and phone-app push registration, with tap-to-jump to the pane.

## Open questions
- Which sessions count as "recently finished", and for how long?
- Who owns the phone-app side of push registration? It wasn't assigned in the meeting.
- No picks were made for room; it was not discussed.
