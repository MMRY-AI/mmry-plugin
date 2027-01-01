#!/bin/bash
# TEMPORARY #31538 (R88 forcing, never merged). One forced case of IB16 in a scratch copy of mmry/.
# usage: run-case.sh NAME STATE REPS FILTER BATSFILE [VAR=value ...]
#   STATE: orig (f363472 formation-state.sh), forced (truncating write with IB_SEEN_GAP), repaired (temp file + rename)
# The probed formation-helper.sh is used in every case; it changes nothing but writes one line per decision to IB_PROBE.
set -u
name=$1 state=$2 reps=$3 filter=$4 file=$5; shift 5
O="$GITHUB_WORKSPACE/tmp-31538-ib16"
T="$RUNNER_TEMP/ib-$name"; rm -rf "$T"; mkdir -p "$T"
cp -a "$GITHUB_WORKSPACE/mmry" "$T/mmry"
cp "$O/formation-helper.sh" "$T/mmry/hooks-handlers/formation-helper.sh"
case "$state" in forced|repaired) cp "$O/$state/formation-state.sh" "$T/mmry/hooks-handlers/formation-state.sh" ;; esac
cp "$O/ib16-customer.bats" "$T/mmry/tests/handlers/ib16-customer.bats"
sed -i 's/\r$//' "$T/mmry/hooks-handlers/formation-helper.sh" "$T/mmry/hooks-handlers/formation-state.sh" "$T/mmry/tests/handlers/ib16-customer.bats"
cd "$T/mmry/tests" || exit 1
echo "CASE $name state=$state reps=$reps filter=[$filter] file=$file env=[$*]"
for i in $(seq 1 "$reps"); do
    P="$T/probe.$i"; : > "$P"
    s=$(date +%s.%N)
    env IB_PROBE="$P" "$@" libs/bats-core/bin/bats -f "$filter" "handlers/$file" > "$T/out.$i" 2>&1; rc=$?
    e=$(date +%s.%N)
    # The suite's fakes only: refuse to print if any key other than fake-key appears.
    if grep -hoE '(X-Api-Key: |MMRY_API_KEY=|_fh_key=)[^ "]+' "$T/out.$i" "$P" 2>/dev/null | grep -vE '(: |=)fake-key$' | grep -q .; then
        echo "CASE $name rep $i rc=$rc REFUSED: a key other than fake-key appears; nothing printed"; continue
    fi
    echo "CASE $name rep $i rc=$rc secs=$(awk -v a="$s" -v b="$e" 'BEGIN{printf "%.1f", b-a}')"
    sed 's/^/  TAP   | /' "$T/out.$i"
    sed 's/^/  PROBE | /' "$P"
done
