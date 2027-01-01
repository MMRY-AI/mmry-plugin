# time-start.sh <label>: how long session-start.sh takes on this bash, by the size of the startup answer.
cd "$1/mmry"; export MMRY_HOST=$2 MMRY_NO_SELF_UPDATE=1; T=$(mktemp -d); export HOME=$T/h CODEX_HOME=$T/h/.codex TMPDIR=$T MMRY_TMPDIR=$T MMRY_API_KEY=k MMRY_API_URL=http://fake.invalid MMRY_AUTH_METHOD=apikey CLAUDE_PLUGIN_ROOT=$PWD; mkdir -p $T/h/.claude $CODEX_HOME $T/bin
cat > $T/bin/curl <<'C'
#!/usr/bin/env bash
o=""; u=""; p=""; for a in "$@"; do [[ "$p" == -o ]] && o="$a"; case "$a" in http*) u="$a";; esac; p="$a"; done
case "$u" in */api/memories/startup*) cat "$BODY" > "$o";; *) printf '[]' > "$o";; esac; printf 200
C
chmod +x $T/bin/curl; export PATH=$T/bin:$PATH BODY=$T/body
for spec in "10 1000" "25 1000" "50 300" "50 1000" "50 3000"; do set -- $spec
  jq -cn --argjson n $1 --argjson c $2 '[range($n)|{id:.,memoryTier:"Operational",category:"Fact",scope:"backend",topic:"Loft \(.)",content:("We agreed with Pavel that the blue door stays open until the kiln is cold; he calls it \"the long night\", and nobody else may move the frames. "*40)[0:$c],createdDate:"2026-12-01T10:00:00",agentName:"Claude Code",visibility:"everyone"}]' > $BODY
  s=$(date +%s); r=$(printf '{"session_id":"s-%s","hook_event_name":"SessionStart","source":"startup","cwd":"/tmp"}' $1$2 | timeout 90 bash hooks-handlers/session-start.sh 2>&1); e=$(( $(date +%s) - s ))
  echo "$3$MMRY_HOST: $1 memories of $2, answer $(wc -c < $BODY) bytes: $e s, $(printf '%s' "$r" | grep -o 'loaded [0-9]* memories' || echo "NO MEMORIES LINE")"
done
