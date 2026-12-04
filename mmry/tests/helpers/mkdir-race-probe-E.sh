#!/bin/bash
# SCRATCH PROBE (Seat E, #35032 IB27), never merged: does this machine's mkdir report success to two processes
# for one directory? Each trial starts two processes that wait on a go file and then run `mkdir D`; a trial is
# bad when both exit 0. Then the same with bash noclobber (set -C; : > F), which is O_EXCL inside bash itself.
set -u
T="${1:-300}"; B="$(mktemp -d)"
echo "mkdir is: $(command -v mkdir) -> $(readlink -f "$(command -v mkdir)")"; mkdir --version 2>&1 | head -1
both=0; for i in $(seq 1 "$T"); do
  d="$B/d$i"; rm -f "$B/go" "$B/r.$i".*
  for p in a b; do ( while [[ ! -f "$B/go" ]]; do :; done; mkdir "$d" 2>/dev/null; echo $? > "$B/r.$i.$p" ) & done
  sleep 0.02; : > "$B/go"; wait
  [[ "$(cat "$B/r.$i.a")" == 0 && "$(cat "$B/r.$i.b")" == 0 ]] && both=$((both+1))
done; echo "mkdir: trials=$T both-succeeded=$both"
both=0; for i in $(seq 1 "$T"); do
  f="$B/f$i"; rm -f "$B/go" "$B/s.$i".*
  for p in a b; do ( while [[ ! -f "$B/go" ]]; do :; done; ( set -C; : > "$f" ) 2>/dev/null; echo $? > "$B/s.$i.$p" ) & done
  sleep 0.02; : > "$B/go"; wait
  [[ "$(cat "$B/s.$i.a")" == 0 && "$(cat "$B/s.$i.b")" == 0 ]] && both=$((both+1))
done; echo "noclobber: trials=$T both-succeeded=$both"
rm -rf "$B"
