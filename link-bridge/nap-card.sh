#!/bin/sh
# What the pane of a napping AI shows: a text, about one megabyte of memory, nothing running. Enter wakes the AI; a click
# on it opens tmux's wake menu (ai-link.conf). nap-card.sh TEXTFILE
trap '' INT QUIT TSTP
stty -echo 2>/dev/null
printf '\033[?25l\033[?7l\033[2J\033[H'
cat "$1" 2>/dev/null
IFS= read -r _ || exit 0
printf '\n  waking up...'
exec "$(dirname "$0")/ai" wake "$TMUX_PANE"
