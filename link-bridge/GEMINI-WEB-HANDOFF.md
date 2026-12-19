# gemini-web handoff (2026-12-18)
Goal: link_gemini / gemini-agent send a prompt through the user's own signed-in Gemini web tab (CDP 127.0.0.1:9333, profile ~/.ai-link/gemini-chrome) and return the reply. Browser automation only, no cookie/token reading.

Status: sign-in works (account shows Pro). Input found. Reply NOT read yet.
- Fixed in gemini-web.mjs CONFIG.selectors: `input` = `div[role="textbox"][contenteditable="true"]` (aria-label "Ask Gemini"; no <rich-textarea> in the new UI). `signInMarker` was a false positive (the account chip links to accounts.google.com); now only ServiceLogin/signin links.
- Live test "Reply with exactly: pong" -> "Timed out waiting for Gemini response after 120s". Unknown which step fails: send button label (not visible while the box is empty), stop button, or `response` selector (`model-response message-content` may be renamed; class names are obfuscated like x9f619).
- Next: in the live tab, type text, inspect the send button (aria-label / data-test-id), get a reply, inspect the reply container, then update SELECTORS (all in one CONFIG at the top of gemini-web.mjs). Page also has a RotateCookies iframe target; pick type "page" with url gemini.google.com/app (there can be 2 tabs).
- Tests: `cd link-bridge && node test.mjs` (74 pass, uses a fake CDP).

## Update: root cause found
Live check showed Gemini DID answer "pong" in the tab; the script timed out because its `response` selector matches nothing (page had 0 `model-response`/`message-content`/`.markdown` nodes) and the send button is not in the DOM with an "Send/Stop" aria-label. Fix: read the reply from the page text after the echoed user prompt (user turn is followed by the model text, then a toolbar: thumb_up/thumb_down/refresh/content_copy), or find the real container by walking up from the element whose text is the reply. Done = reply text stable and the toolbar (thumb_up) present.
