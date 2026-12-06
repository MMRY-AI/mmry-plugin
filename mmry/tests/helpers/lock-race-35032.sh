#!/bin/bash
# 35032 R2 race (seat I, member 598, 2026-12-03). Reproduces two holders of one formation-helper.sh mkdir lock.
#
# What it does: cuts the lock functions VERBATIM out of the formation-helper.sh you name (_fh_now_s, then
# _fh_mtime through the line before _fh_lock, then names_lock= through _fh_nunlock), makes one stale names lock,
# starts N separate bash processes that all wait on a go file, releases them together, and has each one that
# gets the lock log IN and OUT (microseconds) around a short hold. A round passes when no two [IN, OUT]
# intervals overlap and no *.stale.* folder is left. IN is logged after _fh_nlock returns and OUT before
# _fh_nunlock, so a measured overlap is a real one.
#
# Usage:  bash 35032-lock-race-I.sh <path to formation-helper.sh> [N=8] [ROUNDS=10] [noat|stamped] [HOLD=0.3] [--trace]
#   noat     the stale lock has no at file (a holder cut off between mkdir and the stamp), folder 30 s old
#   stamped  the stale lock has at = now - 30, folder 30 s old
#   --trace  also logs which branch of _fh_takeover ran (MVFAIL, REMOVE-STALE, PUT-BACK, ELSE-REMOVE-NOT-STALE)
#
# Measured at 3b6f11d on macOS 14.8.3, /bin/bash 3.2.57: noat 5 of 10 rounds and stamped 8 of 10 rounds had two or
# three concurrent holders. With --trace, every overlapping round, and only those, ran the final else branch:
# a waiter whose stale check passed on the dead lock renamed the winner's fresh lock away, a third waiter's
# mkdir succeeded meanwhile, and the renamer then removed the live lock because the path existed.
# Portable to Git Bash and Linux (GNU touch -d / date +%N), and to macOS (BSD touch -t, python3 for the clock).
set -u
HELPER="${1:?path to formation-helper.sh}"; N="${2:-8}"; ROUNDS="${3:-10}"; KIND="${4:-noat}"; HOLD="${5:-0.3}"; TRACE="${6:-}"
BASE="$(mktemp -d "${TMPDIR:-/tmp}/race35032.XXXXXX")"; F="$BASE/fns.sh"; W="$BASE/w"
{
  grep '^_fh_now_s()' "$HELPER"
  s=$(grep -n '^_fh_mtime()' "$HELPER" | cut -d: -f1); e=$(grep -n '^_fh_lock()' "$HELPER" | cut -d: -f1); sed -n "${s},$((e-1))p" "$HELPER"
  s=$(grep -n '^names_lock=' "$HELPER" | cut -d: -f1); e=$(grep -n '^_fh_nunlock()' "$HELPER" | cut -d: -f1); sed -n "${s},$((e+3))p" "$HELPER"
} > "$F"
if [[ "$TRACE" == "--trace" ]]; then
  awk '
  /mv "\$1" "\$t" 2>\/dev\/null \|\| return 0/ {print "    mv \"$1\" \"$t\" 2>/dev/null || { echo MVFAIL >> \"$W/branches\"; return 0; }"; next}
  /^    if _fh_stale "\$t" "\$2"; then/ {print; print "        echo REMOVE-STALE >> \"$W/branches\""; next}
  /^    elif \[\[ ! -e "\$1" \]\]; then/ {print; print "        echo PUT-BACK >> \"$W/branches\""; next}
  /^_fh_takeover\(\)/ {intake=1} /^_fh_nlock\(\)/ {intake=0}
  /^    else$/ && intake {print; print "        echo ELSE-REMOVE-NOT-STALE >> \"$W/branches\""; next}
  {print}' "$F" > "$F.t" && mv "$F.t" "$F"
fi
bash -n "$F" || { echo "extracted functions do not parse: $F"; exit 2; }
grep -q '^_fh_nlock()' "$F" || { echo "no _fh_nlock in $HELPER"; exit 2; }
us() { local n; n=$(date +%s%N 2>/dev/null); if [[ "$n" =~ ^[0-9]{16,}$ ]]; then echo "${n:0:16}"; else python3 -c 'import time; print(int(time.time()*1e6))'; fi; }
age() { local e=$(( $(date +%s) - $1 )); touch -d "@$e" "$2" 2>/dev/null || touch -t "$(date -r "$e" +%Y%m%d%H%M.%S)" "$2"; }
worker() {
  set -euo pipefail
  names_file="$W/.mmry-helpernames-race"; source "$F"
  while [[ ! -f "$W/go" ]]; do :; done
  if _fh_nlock; then echo "IN $(us) $1" >> "$W/log.$1"; sleep "$HOLD"; echo "OUT $(us) $1" >> "$W/log.$1"; _fh_nunlock
  else echo "FAILOPEN $(us) $1" >> "$W/log.$1"; fi
}
bad=0; tin=0; tfo=0
for r in $(seq 1 "$ROUNDS"); do
  rm -rf "${W:?}"; mkdir -p "$W"; L="$W/.mmry-helpernames-race.lock"; mkdir "$L"
  [[ "$KIND" == "stamped" ]] && echo $(( $(date +%s) - 30 )) > "$L/at"
  age 30 "$L"
  pids=""
  for i in $(seq 1 "$N"); do bash -c "$(declare -f us worker); F='$F' W='$W' HOLD='$HOLD' worker $i" & pids="$pids $!"; done
  sleep 0.5; touch "$W/go"; wait $pids
  cat "$W"/log.* 2>/dev/null | sort -k2,2n > "$W/all"
  ins=$(grep -c '^IN ' "$W/all"); fo=$(grep -c '^FAILOPEN' "$W/all")
  over=$(awk '$1=="IN"{d++; if(d>m)m=d} $1=="OUT"{d--} END{print m+0}' "$W/all")
  left=$(ls -A "$W" | grep -c 'stale')
  br=""; [[ -f "$W/branches" ]] && br="branches: $(sort "$W/branches" | uniq -c | tr -s ' ' | tr '\n' ';')"
  tin=$((tin+ins)); tfo=$((tfo+fo))
  echo "round $r ($KIND): holders=$ins failopen=$fo max-concurrent-holders=$over stale-leftovers=$left $br"
  { [[ "$over" -le 1 ]] && [[ "$left" -eq 0 ]]; } || bad=$((bad+1))
done
echo "SUMMARY $KIND N=$N rounds=$ROUNDS: FAILING rounds (overlap or leftovers)=$bad, holders=$tin, failopen=$tfo"
rm -rf "${BASE:?}"
[[ $bad -eq 0 ]]
