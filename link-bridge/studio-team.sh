#!/bin/zsh
# studio-team.sh [session] [acct]  : new tmux session = agy boss(host) + 4 agy workers + 1 codex runner.
# Each agy pane gets its own HOME for its account (agy-home.sh), so nothing switches the global login.
S=${1:-studio-b}; ACCT=${2:-2}; DIR=$HOME/.claude/mods/ai-link; M=gemini-helium-medium
HM=$(bash $DIR/link-bridge/agy-home.sh $ACCT) || exit 1
agyc() { echo "HOME=$HM LINK_CLI=agy LINK_NAME=$1 exec $HOME/.local/bin/agy --model $M --dangerously-skip-permissions"; }
tmux kill-session -t $S 2>/dev/null
tmux new-session -d -s $S -n team -c $DIR "/bin/zsh -c '$(agyc b-boss)'"
for n in b-core b-ui b-walk b-gemini; do
  sleep 12; tmux split-window -t ${S}:team -c $DIR "/bin/zsh -c '$(agyc $n)'"; tmux select-layout -t ${S}:team tiled
done
sleep 12; tmux split-window -t ${S}:team -c $DIR "zsh -ic 'codex -C $DIR -c mcp_servers.link.env.LINK_NAME=codex-b -c mcp_servers.link.env.LINK_PANE=\$TMUX_PANE'"
tmux select-layout -t ${S}:team tiled
