. "$RUNS/tc5/lib.sh"
cd "$PROD"; git apply --include='mmry/tests/*' "$RUNS/tc5/fix.diff"
one() { ( use "$2"; cd mmry/tests; ./libs/bats-core/bin/bats -f "$T" handlers/foundation-31597-edges.bats 2>&1 | grep -A3 -E '^(not )?ok' | cut -c1-330 | sed "s/^/$1 | $2 | /" ); }
for l in terminal runner; do one "E test only, no fix" $l; done
git apply --include='mmry/hooks-handlers/*' "$RUNS/tc5/fix.diff"; git diff --stat
for l in terminal runner; do one "F with fix" $l; rep "F with fix" $l 30 "$T"; done
( use terminal; cd mmry/tests; ./libs/bats-core/bin/bats handlers/foundation-31597-edges.bats | grep -E '^(not )?ok|^1\.\.' | sed 's/^/F whole file | /' )
