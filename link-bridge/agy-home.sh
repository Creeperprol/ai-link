#!/bin/bash
# agy-home.sh <account>  -> prints the HOME to run agy with for that account.
# agy keeps one login per Mac (keychain gemini/antigravity-unified). To run several agy accounts at once,
# each account other than the live one gets its own home: ~/.ai-accounts/agy/<account>/home. It links every
# entry of the real home except .gemini and Library/Keychains (so agy cannot see the live keychain login),
# links the shared agy settings, and keeps its own login in .gemini/antigravity-cli/antigravity-oauth-token
# (first copied from the login ai-account saved in the keychain). Run `HOME=<that home> agy` to sign in again.
set -euo pipefail
acct=${1:-main}
REAL=${AI_REAL_HOME:-$(dscl . -read "/Users/$(id -un)" NFSHomeDirectory 2>/dev/null | awk '{print $2}')}
[[ -d $REAL ]] || REAL=$HOME
live=$(cat "$REAL/.ai-accounts/agy/current" 2>/dev/null || echo main)
[[ -z $live ]] && live=main
if [[ $acct == "$live" ]]; then echo "$REAL"; exit 0; fi
[[ $acct =~ ^[A-Za-z0-9._-]+$ ]] || { echo "bad account name: $acct" >&2; exit 2; }

H="$REAL/.ai-accounts/agy/$acct/home"
mkdir -p "$H/Library" "$H/.gemini/antigravity-cli"
link() { [[ -e $1 || -L $1 ]] || return 0; [[ -L $2 && $(readlink "$2") == "$1" ]] && return 0; [[ -e $2 && ! -L $2 ]] && return 0; ln -sfn "$1" "$2"; }

shopt -s dotglob nullglob
for e in "$REAL"/*; do
  n=$(basename "$e")
  case $n in .gemini|Library|.Trash|.ai-accounts) continue ;; esac
  link "$e" "$H/$n"
done
link "$REAL/.ai-accounts" "$H/.ai-accounts"
for e in "$REAL"/Library/*; do
  n=$(basename "$e"); [[ $n == Keychains ]] && continue
  link "$e" "$H/Library/$n"
done
for n in config skills antigravity; do link "$REAL/.gemini/$n" "$H/.gemini/$n"; done
for n in settings.json mcp skills bin builtin plugin_cli_shims installation_id; do
  link "$REAL/.gemini/antigravity-cli/$n" "$H/.gemini/antigravity-cli/$n"
done

tok="$H/.gemini/antigravity-cli/antigravity-oauth-token"
if [[ ! -s $tok ]]; then
  blob=$(security find-generic-password -s ai-account.agy-unified -a "$acct" -w 2>/dev/null || true)
  if [[ -n $blob ]]; then
    (umask 077; printf %s "${blob#go-keyring-base64:}" | base64 -D > "$tok")
  else
    fb=$(security find-generic-password -s ai-account.agy-file -a "$acct" -w 2>/dev/null || true)
    [[ -n $fb ]] && (umask 077; printf %s "$fb" | base64 -D > "$tok")
    fu=$(security find-generic-password -s ai-account.agy-file-unified -a "$acct" -w 2>/dev/null || true)
    [[ -n $fu ]] && (umask 077; printf %s "$fu" | base64 -D > "$H/.gemini/antigravity-cli/antigravity-oauth-token-unified")
    [[ -s $tok || -n $fu ]] || echo "agy account '$acct' has no saved login: run HOME=$H agy to sign in" >&2
  fi
  unset blob
fi
echo "$H"
