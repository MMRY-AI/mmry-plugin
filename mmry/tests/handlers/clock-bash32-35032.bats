#!/usr/bin/env bats
# #35032 Mac blocker (1.39.1): bash 3.2, the bash a Mac ships, has no printf %(...)T. The helper interrupt read
# its clock in seconds with `printf -v now '%(%s)T' -1` in five places (lib-helper-clear.sh, formation-helper.sh),
# so on a Mac each read failed: the early clear returned before sending, and the start-intent and 15-second
# checks saw no time. The clock now comes from one shared reader, _fh_epoch_v in lib-helper-clear.sh: the
# builtin where bash has it (4.2 and later, the stop-check.sh pattern), and `date +%s` otherwise, or whenever the
# builtin gives no number.
#
# CLK-01 makes the %(...)T form fail the way bash 3.2's printf does and shows the reader still gives seconds.
# CLK-02 is the control with the real builtin. CLK-03 refuses a %(%s)T read anywhere in the two files outside
# the shared reader, and CLK-04 shows that scan finds one put back.

load '../helpers/test-helper'

LIB="${BATS_TEST_DIRNAME}/../../hooks-handlers/lib-helper-clear.sh"
FH="${BATS_TEST_DIRNAME}/../../hooks-handlers/formation-helper.sh"

# A printf that refuses any %(...)T format, as bash 3.2's does ("invalid format character", status 1), and
# passes everything else to the builtin. Defined in the child shell before the library is sourced.
NO_STRFTIME='printf() {
    local a
    for a in "$@"; do
        case "$a" in *"%("*")T"*) builtin printf "printf: \`(%s: invalid format character\n" "'"'"'" >&2; return 1 ;; esac
    done
    builtin printf "$@"
}'

# Lines, comments excluded, that read the clock with %(%s)T, as "file:line". The shared reader's own line
# carries the marker "#35032-clock" and is the one permitted use.
_epoch_reads() {
    local f n line
    for f in "$@"; do
        n=0
        while IFS= read -r line || [[ -n "$line" ]]; do
            n=$((n + 1))
            [[ "$line" =~ ^[[:space:]]*# ]] && continue
            [[ "$line" == *'%(%s)T'* ]] || continue
            [[ "$line" == *'#35032-clock'* ]] && continue
            echo "${f##*/}:${n}"
        done < "$f"
    done
}

@test "CLK-01: the shared clock gives whole seconds when printf has no %(...)T form, as on bash 3.2 (#35032)" {
    run bash -c "${NO_STRFTIME}"'
        # The stub is live: the builtin form is refused, as bash 3.2 refuses it.
        if printf -v probe "%(%s)T" -1 2>/dev/null; then echo "stub not in force"; exit 9; fi
        source "$1" || exit 2
        _fh_epoch_v || exit 3
        [[ "$_fh_epoch" =~ ^[0-9]{9,12}$ ]] || { echo "not seconds: [$_fh_epoch]"; exit 4; }
        d="$(date +%s)"
        (( d - _fh_epoch <= 5 && _fh_epoch - d <= 5 )) || { echo "far from date: $_fh_epoch vs $d"; exit 5; }
        echo ok' _ "$LIB"
    [ "$status" -eq 0 ]
    [ "$output" = "ok" ]
}

@test "CLK-02: the shared clock gives whole seconds with the real builtin (control) (#35032)" {
    run bash -c '
        source "$1" || exit 2
        _fh_epoch_v || exit 3
        [[ "$_fh_epoch" =~ ^[0-9]{9,12}$ ]] || { echo "not seconds: [$_fh_epoch]"; exit 4; }
        d="$(date +%s)"
        (( d - _fh_epoch <= 5 && _fh_epoch - d <= 5 )) || exit 5
        echo ok' _ "$LIB"
    [ "$status" -eq 0 ]
    [ "$output" = "ok" ]
}

@test "CLK-03: no %(%s)T clock read outside the shared reader in lib-helper-clear.sh or formation-helper.sh (#35032)" {
    run _epoch_reads "$LIB" "$FH"
    [ "$status" -eq 0 ]
    [ -z "$output" ] || { echo "unguarded clock reads: $output"; false; }
    # The shared reader itself is present, once.
    [ "$(grep -c '#35032-clock' "$LIB")" -eq 1 ]
}

@test "CLK-04: refusal control: a %(%s)T read put back into formation-helper.sh is found (#35032)" {
    local copy="${BATS_TEST_TMPDIR}/formation-helper.sh"
    cp "$FH" "$copy"
    printf '%s\n' "    printf -v now '%(%s)T' -1 2>/dev/null || now=\"\"" >> "$copy"
    run _epoch_reads "$copy"
    [ "$status" -eq 0 ]
    [[ "$output" == "formation-helper.sh:"* ]]
}

# CLK-05 and CLK-06 (#35032 CI fixes, Seat F 560): lib-helper-clear.sh declares that it sets no shell options
# (file-integrity.bats, #33033), because codex-hook.sh sources it inside a `set +e` stretch; and its fallback read
# of the Claude Code config file is behind _mmry_claude_config_fallback_ok, false on Codex (#31245 TC6).

@test "CLK-05: sourcing lib-helper-clear.sh leaves the caller's shell options as they were, strict or not (#35032)" {
    run bash -c '
        set +e +u +o pipefail
        before="$-|$(set -o | grep -E "^(errexit|nounset|pipefail)[[:space:]]")"
        source "$1" || exit 2
        after="$-|$(set -o | grep -E "^(errexit|nounset|pipefail)[[:space:]]")"
        [[ "$before" == "$after" ]] || { echo "loose changed: [$before] -> [$after]"; exit 3; }
        set -euo pipefail
        before="$-|$(set -o | grep -E "^(errexit|nounset|pipefail)[[:space:]]")"
        source "$1" || exit 4
        after="$-|$(set -o | grep -E "^(errexit|nounset|pipefail)[[:space:]]")"
        [[ "$before" == "$after" ]] || { echo "strict changed: [$before] -> [$after]"; exit 5; }
        echo ok' _ "$LIB"
    [ "$status" -eq 0 ]
    [ "$output" = "ok" ]
}

@test "CLK-06: the address and key are read from ~/.claude/mmry-config.json on Claude Code and never on Codex (#35032)" {
    local h="${BATS_TEST_TMPDIR}/home"
    mkdir -p "$h/.claude"
    printf '%s' '{"apiUrl":"https://example.invalid","apiKey":"k123"}' > "$h/.claude/mmry-config.json"
    run env -u MMRY_API_KEY -u MMRY_API_URL -u MMRY_AUTH_METHOD -u MMRY_CONFIG_FILE -u CLAUDE_PLUGIN_ROOT \
        HOME="$h" MMRY_HOST=claude-code bash -c 'source "$1" || exit 2; _fh_creds_v || exit 3; echo "$_fh_base"' _ "$LIB"
    [ "$status" -eq 0 ]
    [ "$output" = "https://example.invalid" ]
    run env -u MMRY_API_KEY -u MMRY_API_URL -u MMRY_AUTH_METHOD -u MMRY_CONFIG_FILE -u CLAUDE_PLUGIN_ROOT \
        HOME="$h" MMRY_HOST=codex bash -c 'source "$1" || exit 2; _fh_creds_v && echo "read: $_fh_base"; echo refused' _ "$LIB"
    [ "$status" -eq 0 ]
    [ "$output" = "refused" ]
}
