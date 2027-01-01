#!/bin/bash
# TEMPORARY #31538 (R93 outcomes), never merged: plants one case into the checkout at job time, then proves it landed.
# usage: plant.sh CASE   (plain | gap | break-send | no-replace | ib21)
set -u
case_="$1"
M="$GITHUB_WORKSPACE/mmry"
FS="$M/hooks-handlers/formation-state.sh"
H="$M/tests/helpers/codex-interrupt-budget.bash"
B="$M/tests/handlers/codex-interrupt-budget.bats"
die() { echo "PLANT FAILED: $*"; exit 1; }

plant_gap() { # a 1 s pause between the truncating open of the REAL state file and its first byte (ib16-cause.md case B)
    perl -pi -e 's/\{ printf (?=\x27%s\\n\x27 "\$fid";)/{ sleep 1; printf /' "$FS"
    [[ "$(grep -c '{ sleep 1; printf' "$FS")" -eq 3 ]] || die "gap: expected 3 planted writes"
    echo "PLANT gap: 3 writes in mmry_formation_state_seen (real handler) pause 1 s after truncating"
}
replace_line() { # $1 file, $2 the exact line, $3 its replacement; exactly one line must match
    O="$2" N="$3" awk '$0 == ENVIRON["O"] {print ENVIRON["N"]; n++; next} {print} END {exit (n == 1 ? 0 : 1)}' "$1" > "$1.p" || die "line not found once in $1: $2"
    mv "$1.p" "$1"
}
insert_after() { # $1 file, $2 literal text of the anchor line, INS env: lines to insert after it
    A="$2" awk '{print} index($0, ENVIRON["A"]) {print ENVIRON["INS"]; n++} END {exit (n == 1 ? 0 : 1)}' "$1" > "$1.p" || die "anchor not found once in $1"
    mv "$1.p" "$1"
}

case "$case_" in
    plain) echo "PLANT plain: nothing planted" ;;
    gap) plant_gap ;;
    break-send)
        plant_gap
        INS='    sed -i "s/^_fh_send_fast() { #/_fh_send_fast() { return 0; #/" "$C/plugin/hooks-handlers/formation-helper.sh"
    if grep -q "^_fh_send_fast() { return 0; #" "$C/plugin/hooks-handlers/formation-helper.sh"; then echo "# PLANT break-send: the copy'"'"'s _fh_send_fast returns at once and sends nothing" >&3; else echo "# PLANT break-send NOT APPLIED" >&3; fi' \
            insert_after "$H" '_ib16_write_then_rename "$C/plugin/hooks-handlers/formation-state.sh" || return 2'
        grep -q 'PLANT break-send' "$H" || die "break-send not inserted"
        echo "PLANT break-send: gap in the real writer, and the scratch copy's send removed" ;;
    no-replace)
        plant_gap
        perl -pi -e 's/if \[\[ "\$line" == \*"\$old" \]\]; then/if false; then/' "$H"
        grep -q 'if false; then printf' "$H" || die "no-replace not applied"
        echo "PLANT no-replace: gap in the real writer, and the replacement matches nothing" ;;
    ib21)
        W='for _i in $(seq 1 100); do [[ -e "$NL/at" || ! -d "$NL" ]] && break; sleep 0.05; done; if [[ -d "$NL" ]]; then echo "# PLANT ib21: between the two release steps the spawn took the lock: folder holds [$(ls -A "$NL" | tr "\n" " ")]" >&3; else echo "# PLANT ib21: between the two release steps the spawn took and freed the lock: folder gone" >&3; fi; '
        # New IB21 (the settling code): its standalone release line.
        replace_line "$B" '    rm -f "$NL/at"; rmdir "$NL" 2>/dev/null || true' "    rm -f \"\$NL/at\"; ${W}rmdir \"\$NL\" 2>/dev/null || true"
        # Control: f363472's IB21 with the same plant on its own release line.
        C="$M/tests/handlers/ib21-old-control.bats"
        git -C "$GITHUB_WORKSPACE" show f363472:mmry/tests/handlers/codex-interrupt-budget.bats > "$C"
        replace_line "$C" '    rm -f "$NL/at"; rmdir "$NL"' "    rm -f \"\$NL/at\"; ${W}rmdir \"\$NL\""
        echo "PLANT ib21: the test waits between its two release steps until the spawn has moved (new IB21 and f363472 control)"
        grep -n 'PLANT ib21' "$C" ;;
    *) die "unknown case $case_" ;;
esac
echo "----- the plant, as a diff against the commit -----"
git -C "$GITHUB_WORKSPACE" --no-pager diff
exit 0
