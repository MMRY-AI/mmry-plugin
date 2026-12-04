#!/bin/bash
# SCRATCH PROBE (Seat E, #35032 IB27), never merged: seat I's lock-race-35032.sh with a per-process event log of every
# step of _fh_nlock, _fh_takeover and _fh_nunlock, dumped for every round with an overlap.
# Usage: bash lock-race-probe-E.sh <formation-helper.sh> [N=8] [ROUNDS=20] [noat|stamped] [HOLD=0.3]
set -u
HELPER="${1:?}"; N="${2:-8}"; ROUNDS="${3:-20}"; KIND="${4:-noat}"; HOLD="${5:-0.3}"
BASE="$(mktemp -d "${TMPDIR:-/tmp}/probe35032.XXXXXX")"; F="$BASE/fns.sh"; W="$BASE/w"
{
  # CLOCK=builtin also extracts the shared clock _fh_epoch_v from lib-helper-clear.sh, so _fh_now_s reads the
  # printf builtin as the shipped helper does; CLOCK=date (default) leaves it out and _fh_now_s falls back to date.
  if [[ "${CLOCK:-date}" == builtin ]]; then
    s=$(grep -n '^_fh_epoch_v()' "$(dirname "$HELPER")/lib-helper-clear.sh" | cut -d: -f1)
    sed -n "${s},/^}/p" "$(dirname "$HELPER")/lib-helper-clear.sh"
  fi
  grep '^_fh_now_s()' "$HELPER"
  s=$(grep -n '^_fh_mtime()' "$HELPER" | cut -d: -f1); e=$(grep -n '^_fh_lock()' "$HELPER" | cut -d: -f1); sed -n "${s},$((e-1))p" "$HELPER"
  s=$(grep -n '^names_lock=' "$HELPER" | cut -d: -f1); e=$(grep -n '^_fh_nunlock()' "$HELPER" | cut -d: -f1); sed -n "${s},$((e+3))p" "$HELPER"
} > "$F"
# Instrument by pattern; every inserted line is an ev call, nothing else changes.
awk '
/^_fh_takeover\(\)/ {intk=1}
/^_fh_nlock\(\)/ {intk=0; innl=1}
/^_fh_nunlock\(\)/ {innl=0; innu=1}
intk && /at="\$\(_fh_stamp "\$1"\)"; now="\$\(_fh_now_s\)"/ {print; print "    ev TK-START at=$at now=$now ls=$(ls -lad --time-style=+%s \"$1\" 2>&1 | tr -s \" \")"; next}
intk && /^    if mkdir "\$g" 2>\/dev\/null; then/ {print; print "        ev GUARD-OK g=${g##*/} reread=$(_fh_stamp \"$1\") atfile=$(cat \"$1/at\" 2>&1) mtime=$(_fh_mtime \"$1\")"; next}
intk && /rm -f "\$1\/at" 2>\/dev\/null; rmdir "\$1" 2>\/dev\/null/ {print "            ev REMOVE-LOCK"; print; next}
intk && /ga="\$\(_fh_mtime "\$g"\)"/ {print; print "        ev GUARD-FAIL g=${g##*/} ga=$ga"; next}
intk && /^    \[\[ ! -e "\$1" \]\]$/ {print "    ev TK-RET $([[ -e \"$1\" ]] && echo present || echo gone)"; print; next}
innl && /^    _fh_nlocked=1$/ {print "    ev MKDIR-OK"; print; next}
innu && /rm -f "\$\{names_lock\}\/at"/ {print "    ev UNLOCK"; print; next}
{print}' "$F" > "$F.t" && mv "$F.t" "$F"
bash -n "$F" || { echo "instrumented functions do not parse"; cat "$F"; exit 2; }
echo "clock: ${CLOCK:-date}; _fh_epoch_v extracted: $(grep -c "^_fh_epoch_v()" "$F"); instrumentation points: $(grep -c "^ *ev " "$F") (expect 7)"
us() { local n; n=$(date +%s%N 2>/dev/null); if [[ "$n" =~ ^[0-9]{16,}$ ]]; then echo "${n:0:16}"; else python3 -c 'import time; print(int(time.time()*1e6))'; fi; }
age() { local e=$(( $(date +%s) - $1 )); touch -d "@$e" "$2" 2>/dev/null || touch -t "$(date -r "$e" +%Y%m%d%H%M.%S)" "$2"; }
worker() {
  set -euo pipefail
  WID="$1"; ev() { echo "$(us) w$WID $*" >> "$W/ev.$WID"; }
  names_file="$W/.mmry-helpernames-race"; source "$F"
  while [[ ! -f "$W/go" ]]; do :; done
  if _fh_nlock; then echo "IN $(us) $1" >> "$W/log.$1"; ev HOLD-IN; sleep "$HOLD"; echo "OUT $(us) $1" >> "$W/log.$1"; ev HOLD-OUT; _fh_nunlock
  else echo "FAILOPEN $(us) $1" >> "$W/log.$1"; fi
}
bad=0
for r in $(seq 1 "$ROUNDS"); do
  rm -rf "${W:?}"; mkdir -p "$W"; L="$W/.mmry-helpernames-race.lock"; mkdir "$L"
  [[ "$KIND" == "stamped" ]] && echo $(( $(date +%s) - 30 )) > "$L/at"
  age 30 "$L"
  echo "round $r setup: now=$(date +%s) L0=$(ls -lad --time-style=+%s "$L" | tr -s ' ') stat=$(stat -c '%Y %Z %i' "$L")"
  pids=""
  for i in $(seq 1 "$N"); do bash -c "$(declare -f us worker); F='$F' W='$W' HOLD='$HOLD' worker $i" & pids="$pids $!"; done
  sleep 0.5; touch "$W/go"; wait $pids
  cat "$W"/log.* 2>/dev/null | sort -k2,2n > "$W/all"
  over=$(awk '$1=="IN"{d++; if(d>m)m=d} $1=="OUT"{d--} END{print m+0}' "$W/all")
  echo "round $r ($KIND): max-concurrent-holders=$over"
  if [[ "$over" -gt 1 ]]; then bad=$((bad+1)); echo "---- round $r events ----"; cat "$W"/ev.* | sort -k1,1n; echo "---- end round $r ----"; fi
done
echo "PROBE SUMMARY $KIND N=$N rounds=$ROUNDS overlapping=$bad"
rm -rf "${BASE:?}"
