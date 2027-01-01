#!/usr/bin/env bash
# prove.sh <old tree> <new tree>: the count and the starts, the server's c44c1822 against c4f6080, on this system's bash.
O=$(cd "$1" && pwd)/mmry; N=$(cd "$2" && pwd)/mmry; bash --version | head -1
J=$(command -v jq); T=$(mktemp -d); export LC_CTYPE=${LC_CTYPE:-}
body() { jq -cn --argjson n "$1" --argjson c "$2" --arg p "$3" '[range($n)|{id:.,memoryTier:"Operational",category:"Fact",scope:"backend",topic:"Loft \(.)",content:($p+("Café \"memoryTier\": 😀 naïve, the key is in C:\\loft. We agreed that the door stays open. "*40)[0:$c]),createdDate:"2026-12-01T10:00:00"}]' | tr -d '\r'; }
sed -n '/^    _mmry_count_tier() {/,/}$/p' "$O/hooks-handlers/session-start.sh" | head -1 | sed 's/_mmry_count_tier/old_count/' > "$T/o.sh"
sed -n '/^    _mmry_count_tier() {/,/^    }/p' "$N/hooks-handlers/session-start.sh" | sed 's/_mmry_count_tier/new_count/' > "$T/n.sh"
cmp -s "$O/hooks-handlers/session-start.sh" "$N/hooks-handlers/session-start.sh" && { echo "VOID: both trees have the same session-start.sh"; exit 1; }
set -e; . "$T/o.sh"; . "$T/n.sh"; declare -F old_count new_count; set +e; bad=0; tried=0
for n in 0 1 20 50; do for k in $(seq 0 13) 29 30; do p=$(printf "%${k}s" '' | tr ' ' x)
  MMRY_RESPONSE=$(body $n 230 "$p"); old_count; a=$count; new_count; b=$count; c=$(printf '%s' "$MMRY_RESPONSE" | jq length | tr -d '\r'); tried=$((tried+1))
  [ "$a" = "$b" ] && [ "$b" = "$c" ] && [ "$c" = "$n" ] || { bad=$((bad+1)); echo "WRONG n=$n k=$k old=$a new=$b jq=$c"; }; done; done
# An accented letter and the key itself across byte 4,096, at every offset.
for off in $(seq 4075 4100); do for what in 'é' '😀' '","memoryTier":"'; do f=$(printf "%$((off-20))s" '' | tr ' ' x)
  MMRY_RESPONSE="[{\"id\":1,\"topic\":\"$f$what\",\"memoryTier\":\"Operational\"}]"; old_count; a=$count; new_count; tried=$((tried+1)); [ "$a" = "$count" ] || { bad=$((bad+1)); echo "WRONG at $off $what: old=$a new=$count"; }; done; done
echo "COUNT: $tried answers of 0, 1, 20 and 50 memories and across byte 4,096, old and new differ in $bad"
mkdir -p "$T/bin"; cat > "$T/bin/curl" <<'C'
#!/usr/bin/env bash
o=""; u=""; p=""; for a in "$@"; do [[ "$p" == -o ]] && o="$a"; case "$a" in http*) u="$a";; esac; p="$a"; done
case "$u" in */api/memories/startup*) cat "$BODY" > "$o";; *) printf '[]' > "$o";; esac; printf 200
C
chmod +x "$T/bin/curl"; export PATH="$T/bin:$PATH" BODY="$T/body"
# One tree at one path for both, so that a path in the output is not a difference.
start() { rm -rf "$T/run"; mkdir -p "$T/run/h/.claude" "$T/run/h/.codex" "$T/run/t"
  cp "$1/hooks-handlers/session-start.sh" "$T/tree/hooks-handlers/session-start.sh"
  printf '{"session_id":"s-1","hook_event_name":"SessionStart","source":"startup","cwd":"%s"}' "$T" | env MMRY_HOST=$2 MMRY_NO_SELF_UPDATE=1 HOME="$T/run/h" CODEX_HOME="$T/run/h/.codex" TMPDIR="$T/run/t" MMRY_TMPDIR="$T/run/t" MMRY_API_KEY=k MMRY_API_URL=http://fake.invalid MMRY_AUTH_METHOD=apikey CLAUDE_PLUGIN_ROOT="$T/tree" bash "$T/tree/hooks-handlers/session-start.sh" > "$3.out" 2> "$3.err"
  echo "exit $?" >> "$3.out"; cat "$T"/run/t/*emories* > "$3.mem" 2>/dev/null; }
mkdir -p "$T/tree"; cp -R "$N/hooks-handlers" "$N/.claude-plugin" "$N/vendor" "$T/tree/"
for h in claude-code codex; do for n in 0 1 20 50; do body $n 230 "" > "$BODY"; start "$O" $h "$T/a"; start "$N" $h "$T/b"
  r=same; for x in out err mem; do cmp -s "$T/a.$x" "$T/b.$x" || r="DIFFERENT in $x"; done
  echo "START $h, $n memories: $r, $(wc -c < "$T/a.out" | tr -d ' ') bytes said, $(wc -c < "$T/a.mem" | tr -d ' ') bytes in the memories file, $(grep -o 'loaded [0-9]* memories\|loaded no memories' "$T/b.out")"; [ "$r" = same ] || { diff "$T/a.out" "$T/b.out" | cut -c1-400; diff "$T/a.err" "$T/b.err" | head -5; }; done; done
for s in "20 1000" "50 3000"; do set -- $s; body $1 $2 "" > "$BODY"; for v in new old; do [ "$v" = old ] && [ "${SKIP_OLD_BIG:-}" = 1 ] && [ $1 = 50 ] && continue
  [ $v = old ] && t=$O || t=$N; b=$(date +%s); start "$t" codex "$T/c"; echo "TIME codex $v, $1 memories of $2: $(( $(date +%s) - b )) s, $(grep -o 'loaded [0-9]* memories' "$T/c.out")"; done; done
rm -rf "$T"
