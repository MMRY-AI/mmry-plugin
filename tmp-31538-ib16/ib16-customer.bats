#!/usr/bin/env bats
# TEMPORARY #31538 (R88 item 5, never merged): what a lost deferred clear means for a customer on Codex.
# Run only in the scratch copy with the forced state writer (IB_SEEN_GAP, IB_DEFERRED_PRE). Green here means the
# clear is LOST FOR GOOD through the member's Stop: no clear is sent, the mark stays, and the interrupted helper
# stays listed, because the Codex branch of reconcile keeps the mark while a helper is listed
# (formation-helper.sh:682 at f363472).

load '../helpers/test-helper'
load '../helpers/codex-interrupt-budget'

_say() { printf '# %s\n' "$*" >&3; }

@test "IB16-C: a lost deferred clear: the member's next two Stops send no clear and the mark stays" {
    _spawned_and_started
    _hold_lock
    _codex_event PostToolUse "$(_fixture interrupt-post)"
    [[ -f "$SVC/mark" ]] || { _release_lock; echo "the mark was cleared while the lock was held"; return 1; }
    _release_lock
    local n
    n="$(_await_clears 20 1)"
    _say "after the interrupt and 20 s: clears=$n mark=$([[ -f "$SVC/mark" ]] && echo set || echo gone) helpers=[$(_file | tr '\n' ' ')]"
    [ "$n" -eq 0 ] || { echo "the deferred clear was NOT lost in this run (clears=$n), so the Stop case is not reached"; return 1; }
    _reset_log
    _codex_event Stop "$(_fixture main-stop)"
    _await_unlocked 20 || true
    sleep 3
    _say "after Stop 1: clears=$(_n_clears) mark=$([[ -f "$SVC/mark" ]] && echo set || echo gone) helpers=[$(_file | tr '\n' ' ')] requests=[$(tr -d '\r' < "$URLS" | sed 's/ --max-time.*//' | tr '\n' ';')]"
    _codex_event Stop "$(_fixture main-stop)"
    _await_unlocked 20 || true
    sleep 3
    _say "after Stop 2: clears=$(_n_clears) mark=$([[ -f "$SVC/mark" ]] && echo set || echo gone) helpers=[$(_file | tr '\n' ' ')]"
    [ "$(_n_clears)" -eq 0 ] || { echo "a Stop cleared the mark: the loss is NOT permanent"; return 1; }
    [[ -f "$SVC/mark" ]] || { echo "the mark is gone"; return 1; }
    [[ "$(_running)" == "$AGENT_A" ]] || { echo "the helper is no longer listed: [$(_file)]"; return 1; }
}
