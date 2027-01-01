. "$RUNS/tc5/lib.sh"
who() { ( use "$2"; cd "$PROD/mmry/tests"; echo "WHO run: $1 | $2 | $(loc)"; ./libs/bats-core/bin/bats -f 'WHO' handlers/foundation-31597-edges.bats 2>&1 | cut -c1-360 ); }
cat "$RUNS/tc5/who.bats" >> "$PROD/mmry/tests/handlers/foundation-31597-edges.bats"
who "released 2.27.1" terminal; who "released 2.27.1" runner
( use terminal; printf '\237\230\200 {"version":"9.9.9"}\n' | grep -oE '"version":"[0-9.]+"'; echo "aside, stop-check: grep after a cut character rc=$?" )
echo "=== branch head with the fix"; PROD="$HEAD_DIR"; cd "$PROD"; git log -1 --format='%h %s'
git apply --include='mmry/tests/*' "$RUNS/tc5/fix.diff"; rep "N new test, no fix" terminal 3 "$T"
git apply --include='mmry/hooks-handlers/*' "$RUNS/tc5/fix.diff"; for l in terminal red runner; do rep "N with fix" $l 30 "$T"; done
( use terminal; cd mmry/tests; ./libs/bats-core/bin/bats handlers/foundation-31597-edges.bats | grep -cE '^ok' | sed 's/^/N whole file with fix, ok: /' )
cat "$RUNS/tc5/who.bats" >> mmry/tests/handlers/foundation-31597-edges.bats; who "with fix" terminal
