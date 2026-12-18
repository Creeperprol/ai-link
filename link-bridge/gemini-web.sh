#!/usr/bin/env bash
# Launch Google Chrome with a dedicated profile (~/.ai-link/gemini-chrome) and remote debugging
# on 127.0.0.1:9333 so link_gemini can automate the user's logged-in gemini.google.com session.
set -euo pipefail

PORT="${GEMINI_CDP_PORT:-9333}"
PROFILE="${GEMINI_CHROME_PROFILE:-$HOME/.ai-link/gemini-chrome}"
URL="https://gemini.google.com/app"

if command -v curl >/dev/null 2>&1 && curl -fsS "http://127.0.0.1:$PORT/json/version" >/dev/null 2>&1; then
  echo "Gemini Chrome is already running on 127.0.0.1:$PORT (profile: $PROFILE)."
  exit 0
fi

CHROME=""
if [[ "$(uname -s)" == "Darwin" ]]; then
  for c in \
    "/Applications/Google Chrome.app/Contents/MacOS/Google Chrome" \
    "/Applications/Google Chrome Canary.app/Contents/MacOS/Google Chrome Canary" \
    "/Applications/Chromium.app/Contents/MacOS/Chromium"; do
    if [[ -x "$c" ]]; then CHROME="$c"; break; fi
  done
else
  for c in google-chrome google-chrome-stable chromium chromium-browser; do
    if command -v "$c" >/dev/null 2>&1; then CHROME="$(command -v "$c")"; break; fi
  done
fi

if [[ -z "$CHROME" ]]; then
  echo "Google Chrome not found. Install Chrome and retry." >&2
  exit 1
fi

mkdir -p "$PROFILE"
nohup "$CHROME" \
  --user-data-dir="$PROFILE" \
  --remote-debugging-port="$PORT" \
  --no-first-run \
  --no-default-browser-check \
  "$URL" >/dev/null 2>&1 &

echo "Launched Chrome on 127.0.0.1:$PORT (profile: $PROFILE). Sign in at $URL if prompted."
