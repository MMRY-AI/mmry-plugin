#!/usr/bin/env bats
# #35032 IB27, the ubuntu cause: the Rust coreutils that Ubuntu now ships (uutils 0.10.0 on the CI runner) has a
# mkdir that reports success to two processes for one folder. Measured on the runner (draft PR #216, run
# 47277356613): two processes running `mkdir D` at once both exited 0 in 390 of 400 trials, where bash's own
# noclobber create (set -C, O_EXCL) let both through in 0 of 400. formation-helper.sh took its helpers lock and its
# names lock with mkdir, so on that system two hooks could hold one lock: IB27 saw two or three holders in most
# rounds, with no takeover involved.
#
# The lock is now held by whoever creates its stamp file with noclobber, whatever mkdir answers; the takeover guard
# is a noclobber file too. These cases put a mkdir that always answers 0 first, the uutils behaviour at its worst,
# and race two takers directly. Every case is red on a lock that trusts mkdir.
#   LT1 the names lock is held: a second taker with the lying mkdir does not get it
#   LT2 the helpers lock is held: a second taker with the lying mkdir does not get it
#   LT3 eight takers at once on a free names lock with the lying mkdir: never two holders
#   LT4 control: with the lock free, a taker gets it at once, and releasing it leaves nothing behind
#   LT5, LT6 a holder taken over after stalling past the limit releases without removing the new holder's lock

load '../helpers/test-helper'

# The lock functions cut from formation-helper.sh verbatim, as tests/helpers/lock-race-35032.sh cuts them: the
# clock, _fh_mtime through _fh_lock's end, _fh_unlock, and names_lock through _fh_nunlock.
_cut_lock_functions() {
    local h="$BATS_TEST_DIRNAME/../../hooks-handlers/formation-helper.sh" s e
    {
        grep '^_fh_now_s()' "$h"
        s=$(grep -n '^_fh_unlock()' "$h" | cut -d: -f1); sed -n "${s},/^}/p" "$h"
        s=$(grep -n '^_fh_mtime()' "$h" | cut -d: -f1); e=$(grep -n '^_fh_lock()' "$h" | cut -d: -f1)
        sed -n "${s},$((e - 1))p" "$h"; sed -n "${e},/^}/p" "$h"
        s=$(grep -n '^names_lock=' "$h" | cut -d: -f1); e=$(grep -n '^_fh_nunlock()' "$h" | cut -d: -f1)
        sed -n "${s},$((e + 3))p" "$h"
    } > "$1"
}

setup() {
    FNS="$TEST_TMPDIR/lock-fns.sh"; _cut_lock_functions "$FNS"
    bash -n "$FNS"
    # The uutils mkdir at its worst: it makes the folder when it can and answers 0 either way.
    LYING_MKDIR='mkdir() { command mkdir "$@" 2>/dev/null; return 0; }'
    W="$TEST_TMPDIR/w"; mkdir -p "$W"
}

# A shell with the lock functions, the lying mkdir and the lock paths set; runs $1.
_with_lock() {
    bash -c "set -u; ${LYING_MKDIR}
        names_file='$W/names'; set_file='$W/set'; lock_dir=\"\${set_file}.lock\"; _fh_locked=''
        source '$FNS'
        $1"
}

@test "LT1: the names lock is held: a second taker with a mkdir that always answers 0 does not get it (#35032)" {
    # The first taker removes its marker before it releases, so a second taker that gets the lock while the marker
    # is still there held it at the same time; one that gets it after the release (its wait is 5 s) is correct.
    _with_lock '_fh_nlock || exit 9; echo held > "'"$W"'/first"; sleep 4; rm -f "'"$W"'/first"; _fh_nunlock' &
    local first=$!
    local i; for (( i = 0; i < 50; i++ )); do [[ -f "$W/first" ]] && break; sleep 0.1; done
    [[ -f "$W/first" ]] || { echo "the first taker never got the free lock"; return 1; }
    run _with_lock 'if _fh_nlock; then [[ -f "'"$W"'/first" ]] && echo SECOND-HOLDER; _fh_nunlock; else echo refused; fi'
    wait "$first"
    [[ "$output" != *SECOND-HOLDER* ]] || { echo "a second taker held the names lock while the first held it"; return 1; }
}

@test "LT2: the helpers lock is held: a second taker with a mkdir that always answers 0 does not get it (#35032)" {
    _with_lock '_fh_lock 1 || exit 9; echo held > "'"$W"'/first"; sleep 4; rm -f "'"$W"'/first"; _fh_unlock' &
    local first=$!
    local i; for (( i = 0; i < 50; i++ )); do [[ -f "$W/first" ]] && break; sleep 0.1; done
    [[ -f "$W/first" ]] || { echo "the first taker never got the free lock"; return 1; }
    run _with_lock 'if _fh_lock 1; then [[ -f "'"$W"'/first" ]] && echo SECOND-HOLDER; _fh_unlock; else echo refused; fi'
    wait "$first"
    [[ "$output" != *SECOND-HOLDER* ]] || { echo "a second taker held the helpers lock while the first held it"; return 1; }
}

@test "LT3: eight takers at once on a free names lock, a mkdir that always answers 0: never two holders (#35032)" {
    local n
    for n in 1 2 3 4 5 6 7 8; do
        _with_lock 'while [[ ! -f "'"$W"'/go" ]]; do :; done
            if _fh_nlock; then
                : > "'"$W"'/in.'"$n"'"
                c=0; for f in "'"$W"'"/in.*; do [[ -e "$f" ]] && c=$((c + 1)); done
                (( c <= 1 )) || echo overlap > "'"$W"'/overlap.'"$n"'"
                sleep 0.2; rm -f "'"$W"'/in.'"$n"'"; _fh_nunlock
            fi' &
    done
    sleep 0.5; : > "$W/go"; wait
    local over; over=$(ls "$W" | grep -c '^overlap\.' || true)
    [ "$over" -eq 0 ] || { echo "$over takers saw another holder inside the lock"; return 1; }
}

@test "LT4: control: a free lock is taken at once and released clean (#35032)" {
    run _with_lock '_fh_nlock && echo got; _fh_nunlock; _fh_lock 1 && echo got2; _fh_unlock'
    [[ "$output" == *got*got2* ]] || { echo "a free lock was not taken: [$output]"; return 1; }
    [[ ! -e "$W/names.lock" && ! -e "$W/set.lock" ]] || { echo "a lock was left behind: $(ls -la "$W")"; return 1; }
}

# A STALLED HOLDER'S RELEASE (J's review of 6241b91, lead 439). A holder that stalls past the lock's limit is taken
# over; its own release later must not remove the new holder's lock, or a third taker gets in. The stalled holder's
# clock is set back past the limit (20 s for the names lock's 10, 100 s for the helpers lock's 90), so the stamp it
# writes is stale; the second taker, in a subshell with the real clock, takes the lock over and keeps it; then the
# stalled holder releases, and the second taker's stamp must still be in the lock.
@test "LT5: a names-lock holder taken over after stalling does not remove the new holder's lock when it releases (#35032)" {
    run _with_lock '
        _fh_now_s() { echo $(( $(date +%s) - 20 )); }
        _fh_nlock || { echo "stalled taker could not take the free lock"; exit 9; }
        ( _fh_nlocked=""; source "'"$FNS"'"; _fh_nlock && echo SECOND-TOOK )
        second="$(cat "$names_lock/at" 2>/dev/null)"
        _fh_nunlock
        now="$(cat "$names_lock/at" 2>/dev/null)"
        echo "second=[$second] after-release=[$now]"
        [[ -n "$second" && "$now" == "$second" ]] && echo KEPT'
    [[ "$output" == *SECOND-TOOK* ]] || { echo "setup: the second taker did not take the stale lock over: $output"; return 1; }
    [[ "$output" == *KEPT* ]] || { echo "the stalled holder's release removed the new holder's lock: $output"; return 1; }
}

@test "LT6: a helpers-lock holder taken over after stalling does not remove the new holder's lock when it releases (#35032)" {
    run _with_lock '
        _fh_now_s() { echo $(( $(date +%s) - 100 )); }
        _fh_lock 1 || { echo "stalled taker could not take the free lock"; exit 9; }
        ( _fh_locked=""; source "'"$FNS"'"; _fh_lock 1 && { trap - EXIT; echo SECOND-TOOK; } )
        second="$(cat "$lock_dir/at" 2>/dev/null)"
        _fh_unlock
        now="$(cat "$lock_dir/at" 2>/dev/null)"
        echo "second=[$second] after-release=[$now]"
        [[ -n "$second" && "$now" == "$second" ]] && echo KEPT'
    [[ "$output" == *SECOND-TOOK* ]] || { echo "setup: the second taker did not take the stale lock over: $output"; return 1; }
    [[ "$output" == *KEPT* ]] || { echo "the stalled holder's release removed the new holder's lock: $output"; return 1; }
}
