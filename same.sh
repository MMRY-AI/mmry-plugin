# same.sh <old mcp-server.sh> <new>: the same bytes out, and the times
x() { sed -n '/^_mcp_json_v() {/,/^}/p' "$1" | sed "s/^_mcp_json_v/$2/"; }; eval "$(x "$1" old)"; eval "$(x "$2" new)"
echo "bash $BASH_VERSION"; bad=0; for k in $(seq 400); do t=""; for ((i=0;i<300;i++)); do printf -v c "\\$(( n=RANDOM%255+1, n/64 ))$(( n/8%8 ))$(( n%8 ))"; (( RANDOM%3 )) && c="ab"; t+="$c"; done; (( k%4 )) || t="$(printf "%$((3900+k%200))s" '')$t"; old "$t"; a="$MMRY_MCP_JSON"; new "$t"; [ "$a" = "$MMRY_MCP_JSON" ] || bad=$((bad+1)); done; echo "400 random texts of all bytes: $bad differ"
m="$(printf '%3990s' '' | tr ' ' a)"; t=""; for ((i=0;i<50;i++)); do t+="$m"$'\033\n'; done; TIMEFORMAT='%R s'
echo "50 memories of 4,000, one ESC each, old"; time old "$t"; echo new; time new "$t"
w=$'\033[31mred\033[0m text '; t=""; for ((i=0;i<11000;i++)); do t+="$w"; done; echo "${#t} characters of coloured terminal text, new"; time new "$t"
t="$(printf '%40000s' '' | tr ' ' '\033')"; echo "40,000 ESC and nothing else, new"; time new "$t"
