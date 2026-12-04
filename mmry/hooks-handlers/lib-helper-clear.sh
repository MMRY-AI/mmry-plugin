#!/usr/bin/env bash
# lib-helper-clear.sh: the Codex helper mark's clear, sent with bash and one curl (#35032, lead 439). Sourced by
# formation-helper.sh (its detached sender) and by codex-hook.sh (the early clear, below). Nothing here starts a
# process except the curl itself.
#
# THE ADDRESS AND THE KEY ARE READ AT SEND TIME, as the client reads them (Seat D's Round 4 checklist): from the
# environment, or else from the same config file mmry_load_config would read, by a plain bash read with no eval
# and no jq. Nothing in the temp folder names a host (Seat D's F8). The reader takes exactly one apiUrl, a plain
# http(s) address with no space, quote or trailing slash, and exactly one apiKey of [A-Za-z0-9._~+/=-] (at most
# 512); the auth method must be apikey or absent. Anything else, and a config with no address (no default host is
# ever taken here), is refused, and the caller falls back to the client's route, whose jq reader is exact.
#
# THE KEY NEVER REACHES AN ARGUMENT LIST: the header goes to curl on its stdin as a config ("-K -").
#
# mmry-lib: sets no shell options
#
# The line above is read by structural/file-integrity.bats (#33033). This file only defines functions and is
# sourced by codex-hook.sh inside its `set +e` stretch, so a strict-mode line here (set -e plus -u and pipefail) would turn it back on
# in that hook. Each function reports failure by its return status and is correct with or without strict mode;
# CLK-05 in handlers/clock-bash32-35032.bats proves a caller's options are as they were after sourcing it.

# Whether the Claude Code config file may be read as a fallback: never on Codex, which must not take the other
# product's account (#31245 TC6). The same test as mmry-client.sh and lib-foundation-key.sh, defined only when the
# caller has not already defined it.
declare -F _mmry_claude_config_fallback_ok >/dev/null 2>&1 || _mmry_claude_config_fallback_ok() {
    [[ "${MMRY_HOST:-}" != "codex" ]]
}

# The clock in whole seconds into _fh_epoch, or 1 when it cannot be read. The builtin where bash has one (4.2 and
# later, as stop-check.sh reads it); bash 3.2, the bash a Mac ships, has no printf %(...)T, so date there, and
# also whenever the builtin gives no number (#35032, the 1.39.1 Mac blocker). The one clock read for this file and
# formation-helper.sh, which sources it.
_fh_epoch_v() {
    _fh_epoch=""
    if (( BASH_VERSINFO[0] > 4 || ( BASH_VERSINFO[0] == 4 && BASH_VERSINFO[1] >= 2 ) )); then
        printf -v _fh_epoch '%(%s)T' -1 2>/dev/null || _fh_epoch=""   #35032-clock
    fi
    [[ "$_fh_epoch" =~ ^[0-9]+$ ]] || _fh_epoch="$(date +%s 2>/dev/null)"
    [[ "$_fh_epoch" =~ ^[0-9]+$ ]]
}

# The API address into _fh_base and the key into _fh_key, or 1 when they cannot be read exactly.
_fh_creds_v() {
    _fh_key=""; _fh_base=""
    local f="" s="" rest="" method="${MMRY_AUTH_METHOD:-}" key="${MMRY_API_KEY:-}" base="${MMRY_API_URL:-}"
    # A bounded count like {1,512} is past some regex libraries' limit of 255 (Git for Windows refuses it), so
    # the lengths are checked on their own below.
    local kre='[A-Za-z0-9._~+/=-]+' ure='https?://[A-Za-z0-9.:_-]+(/[A-Za-z0-9._~-]+)*'
    # The file mmry_load_config would read, in its order. The environment wins over it, field by field.
    if [[ -n "${MMRY_CONFIG_FILE:-}" && -f "$MMRY_CONFIG_FILE" ]]; then f="$MMRY_CONFIG_FILE"
    elif [[ -n "${CLAUDE_PLUGIN_ROOT:-}" && -f "${CLAUDE_PLUGIN_ROOT}/mmry-config.json" ]]; then f="${CLAUDE_PLUGIN_ROOT}/mmry-config.json"
    elif _mmry_claude_config_fallback_ok && [[ -n "${HOME:-}" && -f "${HOME}/.claude/mmry-config.json" ]]; then
        f="${HOME}/.claude/mmry-config.json"
    fi
    if [[ -n "$f" ]]; then
        IFS= read -r -d '' s < "$f" || true
    fi
    if [[ -z "$method" && "$s" == *'"authMethod"'* ]]; then
        rest="${s#*\"authMethod\"}"
        [[ "$rest" != *'"authMethod"'* && "$rest" =~ ^[[:space:]]*:[[:space:]]*\"([a-z]{1,32})\" ]] || return 1
        method="${BASH_REMATCH[1]}"
    fi
    [[ -z "$method" || "$method" == "apikey" ]] || return 1
    if [[ -z "$key" ]]; then
        rest="${s#*\"apiKey\"}"
        [[ "$rest" != "$s" && "$rest" != *'"apiKey"'* ]] || return 1
        [[ "$rest" =~ ^[[:space:]]*:[[:space:]]*\"(${kre})\" ]] || return 1
        key="${BASH_REMATCH[1]}"
    fi
    [[ "$key" =~ ^${kre}$ ]] && (( ${#key} <= 512 )) || return 1
    if [[ -z "$base" ]]; then
        rest="${s#*\"apiUrl\"}"
        [[ "$rest" != "$s" && "$rest" != *'"apiUrl"'* ]] || return 1
        [[ "$rest" =~ ^[[:space:]]*:[[:space:]]*\"(${ure})\" ]] || return 1
        base="${BASH_REMATCH[1]}"
    fi
    [[ "$base" =~ ^${ure}$ ]] && (( ${#base} <= 512 )) || return 1
    _fh_key="$key"; _fh_base="$base"
    return 0
}

# The session header the client sends (_mmry_session_header_v), from the same variables, into _fh_sh.
_fh_session_header_v() {
    local s=""
    _fh_sh=""
    if [[ "${MMRY_HOST:-}" == "codex" && -n "${CODEX_SESSION_ID:-}" ]]; then s="$CODEX_SESSION_ID"
    elif [[ -n "${CLAUDE_SESSION_ID:-}" ]]; then s="$CLAUDE_SESSION_ID"
    elif [[ -n "${CLAUDE_CODE_SESSION_ID:-}" ]]; then s="$CLAUDE_CODE_SESSION_ID"
    elif [[ -n "${CODEX_SESSION_ID:-}" ]]; then s="$CODEX_SESSION_ID"
    fi
    if [[ "$s" =~ ^[A-Za-z0-9._-]{1,128}$ ]]; then _fh_sh="X-MMRY-Session: ${s}"; fi
    return 0
}

# THE EARLY CLEAR (#35032, lead 439's ruling after evidence/diag-35032-r1-r6.md). On a loaded Windows host
# formation-check.sh is a new bash (1.3 s) with a 1.3 s preamble, and the helper's own steps cost 6 s more in
# process starts, so the interrupt's clear started 8 to 13 s after the hook's first line. codex-hook.sh calls
# this with the PostToolUse payload BEFORE it starts formation-check.sh, and it sends the clear at once, with
# bash only and one detached curl, when EVERY one of these holds; any doubt sends nothing and the normal path
# runs as before:
#   - the payload is the main thread's (no agent_id) interrupt (collaborationinterrupt_agent), with exactly one
#     session_id and exactly one target, read by bash patterns;
#   - this session is in a Formation (its state file), and the member-id cache is this user's own (-O) and names
#     that Formation;
#   - the helpers file lists exactly one running helper, and the target is that helper or is linked to it in the
#     names file;
#   - the names file has no spawn: or await: entry (no helper's start in flight), and neither the helpers lock
#     nor the names lock is held (nothing else is changing these files);
#   - no earlier early clear is still on the wire;
#   - the address and the key read cleanly (_fh_creds_v), and printf has a clock (bash 4.2+).
# It records the clear in .mmry-helperearly-<session> ("<agent> <formation> <member> <epoch second>") and curl
# writes its answer to the .code file beside it (empty while on the wire). The helper's normal path then reads
# them: a 2xx is the clear, so it drops clear:pending and sends nothing more; anything else, it sends as before.
# A helper's start waits for an early clear still on the wire before its own running true, so that true lands
# after the earlier false (IB10's race on this path). Both files are written with umask 077; this shell's umask
# is 077 from here on, which is stricter, never looser, for anything it writes after.
# Still quiet, after the record is written: no helper's start under way (an intent less than 30 s old, or one
# being written), neither lock held, no spawn: or await: in the names file, and the helpers file still lists
# exactly this one helper. Usage: _fh_early_quiet TMPDIR SESSION HELPER NOW; 0 when quiet.
_fh_early_quiet() {
    local t="$1" sid="$2" one="$3" now="$4" si="" line n=0 same=""
    local hf="${t}/.mmry-helpers-${sid}" nf="${t}/.mmry-helpernames-${sid}" sf="${t}/.mmry-helperstarting-${sid}"
    if [[ -e "$sf" ]]; then
        IFS= read -r si < "$sf" || true
        si="${si%$'\r'}"
        [[ "$si" =~ ^[0-9]+$ ]] && (( now - si > 30 )) || return 1
    fi
    [[ ! -e "${hf}.lock" && ! -e "${nf}.lock" ]] || return 1
    if [[ -f "$nf" ]]; then
        while IFS= read -r line || [[ -n "$line" ]]; do
            case "${line%$'\r'}" in spawn:*|await:*) return 1 ;; esac
        done < "$nf"
    fi
    [[ -f "$hf" ]] || return 1
    while IFS= read -r line || [[ -n "$line" ]]; do
        line="${line%$'\r'}"
        if [[ "$line" =~ ^[A-Za-z0-9._-]{1,128}$ ]]; then n=$(( n + 1 )); [[ "$line" == "$one" ]] && same=1; fi
    done < "$hf"
    (( n == 1 )) && [[ -n "$same" ]]
}
# Usage: mmry_helper_early_clear PAYLOAD; 0 when the clear was sent, 1 when nothing was sent.
mmry_helper_early_clear() {
    local p="${1:-}" t="${TMPDIR:-/tmp}" rest sid target fid="" c_fid="" c_mid="" line one="" n=0
    local hf nf ef cf body url cfg now="" code="" at=""
    [[ "$p" == *'"collaborationinterrupt_agent"'* && "$p" != *'"agent_id"'* ]] || return 1
    # Exactly one session_id and one target (tool_input may arrive as an object or as JSON text).
    rest="${p#*\"session_id\"}"
    [[ "$rest" != "$p" && "$rest" != *'"session_id"'* ]] || return 1
    [[ "$rest" =~ ^[[:space:]]*:[[:space:]]*\"([A-Za-z0-9._-]{1,128})\" ]] || return 1
    sid="${BASH_REMATCH[1]}"
    rest="${p#*target}"
    [[ "$rest" != "$p" && "$rest" != *target* ]] || return 1
    [[ "$rest" =~ ^\\?\"[[:space:]]*:[[:space:]]*\\?\"(/root/)?([A-Za-z0-9._-]{1,128})\\?\" ]] || return 1
    target="${BASH_REMATCH[2]}"
    # This session's Formation, and a member-id cache of this user's own for it.
    [[ -f "${t}/.mmry-formation-${sid}" ]] || return 1
    IFS= read -r fid < "${t}/.mmry-formation-${sid}" || true
    fid="${fid%$'\r'}"
    [[ "$fid" =~ ^[0-9]+$ ]] || return 1
    [[ -f "${t}/.mmry-helpermid-${sid}" && -O "${t}/.mmry-helpermid-${sid}" ]] || return 1
    read -r c_fid c_mid < "${t}/.mmry-helpermid-${sid}" || true
    [[ "$c_fid" == "$fid" && "$c_mid" =~ ^[0-9]+$ ]] || return 1
    # Nothing else is changing the helpers or names files, and no earlier early clear is on the wire.
    hf="${t}/.mmry-helpers-${sid}"; nf="${t}/.mmry-helpernames-${sid}"
    ef="${t}/.mmry-helperearly-${sid}"; cf="${ef}.code"
    [[ ! -e "${hf}.lock" && ! -e "${nf}.lock" ]] || return 1
    if [[ -f "$ef" && -f "$cf" ]]; then
        IFS= read -r code < "$cf" || true
        [[ -n "$code" ]] || return 1
    fi
    # Exactly one running helper.
    [[ -f "$hf" ]] || return 1
    while IFS= read -r line || [[ -n "$line" ]]; do
        line="${line%$'\r'}"
        if [[ "$line" =~ ^[A-Za-z0-9._-]{1,128}$ ]]; then one="$line"; n=$(( n + 1 )); fi
    done < "$hf"
    (( n == 1 )) || return 1
    # The target is that helper, or linked to it; and no start is in flight.
    if [[ -f "$nf" ]]; then
        while IFS= read -r line || [[ -n "$line" ]]; do
            line="${line%$'\r'}"
            case "$line" in spawn:*|await:*) return 1 ;; esac
        done < "$nf"
    fi
    if [[ "$target" != "$one" ]]; then
        [[ -f "$nf" ]] || return 1
        rest=""
        while IFS= read -r line || [[ -n "$line" ]]; do
            line="${line%$'\r'}"
            [[ "$line" == "task:${one}:${target}" ]] && rest=1
        done < "$nf"
        [[ -n "$rest" ]] || return 1
    fi
    command -v curl >/dev/null 2>&1 || return 1
    _fh_epoch_v || return 1
    now="$_fh_epoch"
    _fh_creds_v || return 1
    _fh_session_header_v
    url="${_fh_base}/api/formations/${fid}/members/${c_mid}/helper"
    body="{\"sessionId\":\"${sid}\",\"running\":false}"
    cfg="header = \"X-Api-Key: ${_fh_key}\""
    [[ -n "$_fh_sh" ]] && cfg+=$'\n'"header = \"${_fh_sh}\""
    _fh_key=""
    umask 077
    : > "$cf" 2>/dev/null || return 1
    printf '%s %s %s %s\n' "$one" "$fid" "$c_mid" "$now" > "$ef" 2>/dev/null || return 1
    # THE RECORD FIRST, THEN THE CHECK (F's Round 5 point 1). A helper's start writes its intent
    # (.mmry-helperstarting-<session>, its epoch second) before it looks for this record, and this path wrote the
    # record before looking for an intent, so whichever of the two looks second sees the other: the start waits
    # for this clear's answer, or this clear is not sent. So after the record: a start's intent less than 30 s
    # old, a lock taken, a start in the names file, or another helper listed meanwhile, and the record is answered
    # "000" (not sent) and nothing goes out; the normal path then sends as before.
    if ! _fh_early_quiet "$t" "$sid" "$one" "$now"; then
        printf '000' > "$cf" 2>/dev/null
        cfg=""
        return 1
    fi
    curl -s -o /dev/null -w '%{http_code}' --connect-timeout 3 --max-time 12 -X PUT -K - \
        -H "Content-Type: application/json; charset=utf-8" --data-binary "$body" "$url" \
        <<< "$cfg" > "$cf" 2>/dev/null &
    cfg=""
    return 0
}
