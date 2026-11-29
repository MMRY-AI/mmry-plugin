#!/usr/bin/env bash
# formation-helper.sh - tell MMRY AI when this member's work is running in a helper agent (#34678,
# DD-209 in MMRY-AI/mmry).
#
# WHY. A member that starts long work in a helper agent is free while the helper runs. The queue offers
# such a member one more piece, and lets it take one, only when MMRY AI knows the helper is running. The
# server stores that as HelperSince on the member's current work, set only by the member itself from its
# own session (PUT /api/formations/{id}/members/{memberId}/helper).
#
# USAGE (from a hook, the payload on stdin)
#   formation-helper.sh start    SubagentStart (Claude Code, measured on 2.1.332; Codex, wired but its
#                                firing NOT measured: the Codex probe is booked for a later session with
#                                Eric). On Codex the first helper tool-stamp (formation-check.sh) also
#                                calls this, the fallback in case SubagentStart does not fire there.
#   formation-helper.sh stop     SubagentStop.
#
# KEYED BY agent_id. A payload without agent_id is not a helper and is ignored. This session keeps the
# helpers it has seen start in ${TMPDIR}/.mmry-helpers-<session>, one agent_id per line, and tells the
# server only at the edges: the first helper starting (running true) and the last one stopping (running
# false). A second helper starting, one of two stopping, or a stop for an agent never seen starting sends
# nothing. Background shell commands raise no hook and are not helpers.
#
# FAIL OPEN, ALWAYS EXIT 0. A hook never fails its host. No Formation, a lead, or no session: nothing is
# sent and nothing printed. A refused or failed call prints W5 once on stderr and keeps no local state, so
# the next helper start tries again.
set -euo pipefail

_fh_dir="${BASH_SOURCE[0]%/*}"
[[ "$_fh_dir" == "${BASH_SOURCE[0]}" ]] && _fh_dir="."
HANDLER_DIR="$_fh_dir"

action="${1:-}"
case "$action" in start|stop) ;; *) exit 0 ;; esac

payload=""
if [[ ! -t 0 && -f "${HANDLER_DIR}/lib-hookread.sh" ]]; then
    # shellcheck source=/dev/null
    source "${HANDLER_DIR}/lib-hookread.sh" 2>/dev/null || exit 0
    mmry_read_hook_payload "${MMRY_HOOK_READ_TIMEOUT:-2}" || true
    payload="${MMRY_HOOK_PAYLOAD:-}"
fi
[[ "$payload" == *'"agent_id"'* ]] || exit 0

[[ -f "${HANDLER_DIR}/lib-host.sh" ]] || exit 0
# shellcheck source=/dev/null
source "${HANDLER_DIR}/lib-host.sh" 2>/dev/null || exit 0
# shellcheck source=/dev/null
source "${HANDLER_DIR}/lib-jq.sh" 2>/dev/null || exit 0
mmry_resolve_jq >/dev/null 2>&1 || exit 0
[[ -n "${MMRY_JQ:-}" ]] || exit 0

_fh_id_re='^[A-Za-z0-9._-]{1,128}$'
parsed="$("$MMRY_JQ" -r '[(.session_id // "" | tostring), (.agent_id // "" | tostring)] | map(gsub("[\u001f\r\n]"; " ")) | join("\u001f")' <<< "$payload" 2>/dev/null || true)"
parsed="${parsed//$'\r'/}"
[[ "$parsed" == *$'\037'* ]] || exit 0
IFS=$'\037' read -r payload_sid agent <<< "$parsed" || true
[[ "$agent" =~ $_fh_id_re ]] || exit 0

sid="$payload_sid"
[[ "$sid" =~ $_fh_id_re ]] || sid="$(mmry_session_id 2>/dev/null || true)"
[[ "$sid" =~ $_fh_id_re ]] || exit 0

# A member at all? One file test before any call.
[[ -f "${HANDLER_DIR}/formation-state.sh" ]] || exit 0
# shellcheck source=/dev/null
source "${HANDLER_DIR}/formation-state.sh" 2>/dev/null || exit 0
mmry_formation_state_read "$sid" || exit 0
fid="$MMRY_FS_FORMATION"
[[ "$fid" =~ ^[0-9]+$ ]] || exit 0

set_file="${TMPDIR:-/tmp}/.mmry-helpers-${sid}"
known=()
if [[ -f "$set_file" ]]; then
    while IFS= read -r _line || [[ -n "$_line" ]]; do
        _line="${_line%$'\r'}"
        [[ "$_line" =~ $_fh_id_re ]] && known+=("$_line")
    done < "$set_file"
fi
_fh_has() { local a; for a in ${known[@]+"${known[@]}"}; do [[ "$a" == "$1" ]] && return 0; done; return 1; }

_fh_write() {
    # The set, one agent_id per line; removed when empty.
    if (( ${#known[@]} == 0 )); then rm -f "$set_file" 2>/dev/null || true; return 0; fi
    ( umask 077; printf '%s\n' "${known[@]}" > "$set_file" ) 2>/dev/null || true
}

if [[ "$action" == "start" ]]; then
    if _fh_has "$agent"; then exit 0; fi
    if (( ${#known[@]} > 0 )); then
        # Another helper already runs and the server already knows: only remember this one.
        known+=("$agent"); _fh_write; exit 0
    fi
    running=true
else
    _fh_has "$agent" || exit 0
    rest=()
    for a in ${known[@]+"${known[@]}"}; do [[ "$a" == "$agent" ]] || rest+=("$a"); done
    known=(${rest[@]+"${rest[@]}"})
    if (( ${#known[@]} > 0 )); then _fh_write; exit 0; fi
    running=false
fi

# The edge: one roster read for this session's own live entry, then the helper call.
[[ -f "${HANDLER_DIR}/mmry-client.sh" ]] || exit 0
# shellcheck source=/dev/null
source "${HANDLER_DIR}/mmry-client.sh" 2>/dev/null || exit 0
command -v curl >/dev/null 2>&1 || exit 0
mmry_load_config >/dev/null 2>&1 || true
MMRY_HTTP_CONNECT_TIMEOUT=3 MMRY_HTTP_MAX_TIME=8

_fh_not_recorded() {
    # W5, only for a start: a stop that fails leaves the server's mark to the next Done, and says nothing.
    if [[ "$running" == "true" ]]; then
        [[ -f "${HANDLER_DIR}/lib-wording-34678.sh" ]] && source "${HANDLER_DIR}/lib-wording-34678.sh" 2>/dev/null || true
        printf '%s\n' "${MMRY_QUEUE_HELPER_NOT_RECORDED:-}" >&2
    fi
    rm -f "$set_file" 2>/dev/null || true
    exit 0
}

mmry_get_formation "$fid" "$sid" >/dev/null 2>&1 || exit 0
own="$(printf '%s' "${MMRY_RESPONSE:-}" | "$MMRY_JQ" -r --arg s "$sid" \
    '[(.members // [])[] | select(.sessionId == $s and .leftDate == null)][0] | "\(.id // "") \(.role // "")"' 2>/dev/null || true)"
own="${own//$'\r'/}"
mid="${own%% *}"; role="${own#* }"
[[ "$mid" =~ ^[0-9]+$ ]] || exit 0
[[ "$(printf '%s' "$role" | tr '[:upper:]' '[:lower:]')" != "lead" ]] || exit 0

if mmry_set_formation_member_helper "$fid" "$mid" "$sid" "$running" >/dev/null 2>&1; then
    if [[ "$running" == "true" ]]; then known=("$agent"); fi
    _fh_write
    exit 0
fi
_fh_not_recorded
