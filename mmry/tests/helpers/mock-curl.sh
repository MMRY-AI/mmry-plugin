#!/usr/bin/env bash
# mock-curl.sh — Drop-in curl replacement for testing.
# Prepend the directory containing this script to PATH to intercept curl calls.
# Returns canned responses based on URL patterns.
# Logs all calls to $TEST_TMPDIR/curl-log.txt (or /tmp/curl-log.txt).

LOG_FILE="${TEST_TMPDIR:-/tmp}/curl-log.txt"

# Parse curl arguments to extract URL, method, body, and output file
URL=""
METHOD="GET"
BODY=""
OUTPUT_FILE=""
WRITE_OUT=""

args=("$@")
i=0
while (( i < ${#args[@]} )); do
    case "${args[$i]}" in
        -X) (( i++ )); METHOD="${args[$i]}" ;;
        -d) (( i++ )); BODY="${args[$i]}" ;;
        --data-binary)
            (( i++ ))
            _dbarg="${args[$i]}"
            if [[ "$_dbarg" == @* ]]; then
                # Read body from file (--data-binary @filename)
                _bodyfile="${_dbarg:1}"
                if [[ -f "$_bodyfile" ]]; then
                    BODY="$(cat "$_bodyfile")"
                fi
            else
                BODY="$_dbarg"
            fi
            ;;
        -o) (( i++ )); OUTPUT_FILE="${args[$i]}" ;;
        -w) (( i++ )); WRITE_OUT="${args[$i]}" ;;
        -s|-S) ;; # silent flags, ignore
        -H) (( i++ )) ;; # headers, skip
        -D|--dump-header) (( i++ )) ;; # response-header file (#34828: _mmry_request reads Retry-After from it), skip
        --connect-timeout|--max-time) (( i++ )) ;; # timeouts, skip
        -*) ;; # other flags, ignore
        *)
            # Positional argument = URL
            if [[ -z "$URL" ]]; then
                URL="${args[$i]}"
            fi
            ;;
    esac
    (( i++ ))
done

# Log the call
echo "${METHOD} ${URL} ${BODY}" >> "$LOG_FILE"

# An optional delay, in whole seconds (#31597 r2). A test that drives the per-prompt hook's background
# refresh uses it so the refresh cannot land before the prompt that started it has read the set.
[[ "${MOCK_CURL_DELAY:-}" =~ ^[0-9]+$ ]] && sleep "$MOCK_CURL_DELAY"

# Determine response based on URL pattern
HTTP_CODE="500"
RESPONSE_BODY='{"error":"Unexpected request"}'

    # Per-URL override files: write HTTP_CODE to $TEST_TMPDIR/mock-override-<endpoint>-code
    # and RESPONSE_BODY to $TEST_TMPDIR/mock-override-<endpoint>-body
    # Supported endpoint slugs: login, apikey, device, device-status
    # device-status also takes a sequence, one answer per poll: see mock-device-status-answers below.

case "$URL" in
    */api/health/db)
        HTTP_CODE="200"
        RESPONSE_BODY='{"status":"Healthy","database":"Connected"}'
        ;;
    */api/health)
        HTTP_CODE="200"
        RESPONSE_BODY='{"status":"Healthy"}'
        ;;
    */api/auth/device/*/status)
        # AN ANSWER PER POLL (#36145). $TEST_TMPDIR/mock-device-status-answers holds one line per
        # poll, "<http code> <body>", answered in order, the last repeated once they run out. The
        # count of polls answered is kept in mock-device-status-answers.served. This is how a test
        # answers pending while the approver signs in at Google or Microsoft, then the approval.
        _ds_seq="${TEST_TMPDIR:-/tmp}/mock-device-status-answers"
        if [[ -f "$_ds_seq" ]]; then
            _ds_n="$(cat "${_ds_seq}.served" 2>/dev/null || echo 0)"
            [[ "$_ds_n" =~ ^[0-9]+$ ]] || _ds_n=0
            _ds_n=$(( _ds_n + 1 ))
            echo "$_ds_n" > "${_ds_seq}.served"
            _ds_line="$(sed -n "${_ds_n}p" "$_ds_seq")"
            [[ -n "$_ds_line" ]] || _ds_line="$(tail -n 1 "$_ds_seq")"
            HTTP_CODE="${_ds_line%% *}"
            RESPONSE_BODY="${_ds_line#* }"
        elif [[ -f "${TEST_TMPDIR:-/tmp}/mock-override-device-status-code" ]]; then
            HTTP_CODE="$(cat "${TEST_TMPDIR}/mock-override-device-status-code")"
            RESPONSE_BODY="$(cat "${TEST_TMPDIR}/mock-override-device-status-body" 2>/dev/null || echo '')"
        else
            HTTP_CODE="200"
            RESPONSE_BODY='{"status":"authorized","apiKey":"mock-device-auth-key-xyz789"}'
        fi
        ;;
    */api/auth/device)
        if [[ -f "${TEST_TMPDIR:-/tmp}/mock-override-device-code" ]]; then
            HTTP_CODE="$(cat "${TEST_TMPDIR}/mock-override-device-code")"
            RESPONSE_BODY="$(cat "${TEST_TMPDIR}/mock-override-device-body" 2>/dev/null || echo '')"
        else
            HTTP_CODE="200"
            RESPONSE_BODY='{"deviceCode":"TESTCODE","verificationUrl":"https://mmryai.com/authorize","expiresIn":600,"interval":2}'
        fi
        ;;
    */api/auth/login)
        if [[ -f "${TEST_TMPDIR:-/tmp}/mock-override-login-code" ]]; then
            HTTP_CODE="$(cat "${TEST_TMPDIR}/mock-override-login-code")"
            RESPONSE_BODY="$(cat "${TEST_TMPDIR}/mock-override-login-body" 2>/dev/null || echo '')"
        else
            HTTP_CODE="200"
            RESPONSE_BODY='{"token":"mock-jwt-token","expiresAt":"2099-01-01T00:00:00Z"}'
        fi
        ;;
    */api/auth/apikey)
        if [[ -f "${TEST_TMPDIR:-/tmp}/mock-override-apikey-code" ]]; then
            HTTP_CODE="$(cat "${TEST_TMPDIR}/mock-override-apikey-code")"
            RESPONSE_BODY="$(cat "${TEST_TMPDIR}/mock-override-apikey-body" 2>/dev/null || echo '')"
        else
            HTTP_CODE="201"
            RESPONSE_BODY='{"id":1,"apiKey":"mock-generated-key-abc123","keyPrefix":"abcd1234","label":"test"}'
        fi
        ;;
    # ── structured record types (#31460) ──
    # Order matters: the most specific pattern first, because case takes the FIRST match.
    # Record history (#31384, ported by #31827): oldest first, the creation values included.
    */api/databases/*/entries/*/history)
        HTTP_CODE="200"
        RESPONSE_BODY='{"entryId":9137,"changes":3,"history":[{"changedAt":"2026-10-01T10:00:00Z","field":"status","label":"Status","kind":"set","previous":null,"current":"open","changedBy":"Probe User"},{"changedAt":"2026-10-02T10:00:00Z","field":"status","label":"Status","kind":"changed","previous":"open","current":"in progress","changedBy":"Probe User"},{"changedAt":"2026-10-03T10:00:00Z","field":"~content~","label":"The memory itself","kind":"changed","previous":"Still open.","current":"Done.","changedBy":null}]}'
        ;;
    */api/databases/*/entries*)
        if [[ "$METHOD" == "POST" ]]; then
            HTTP_CODE="201"
            RESPONSE_BODY='{"outcome":"structured.created","memoryId":99,"entryId":7}'
        elif [[ "$URL" == *"fields=nope"* ]]; then
            # #33198: a field the database does not declare is refused, naming the declared ones.
            HTTP_CODE="400"
            RESPONSE_BODY='{"error":"This database does not declare the field '"'"'nope'"'"', so nothing was read. Ask only for fields it declares: severity and triggers."}'
        else
            HTTP_CODE="200"
            # #33198: the route answers only the named fields (fields=severity) and no note when
            # includeNote=false; with neither, every field and the note, as before.
            _n1='"note":"Migraine on Tuesday after red wine.",'
            _n2='"note":"Mild one on Friday.",'
            [[ "$URL" == *"includeNote=false"* ]] && { _n1=""; _n2=""; }
            _v1='{"severity":7,"triggers":["red wine"]}'
            _v2='{"severity":3,"triggers":null}'
            [[ "$URL" == *"fields=severity"* ]] && { _v1='{"severity":7}'; _v2='{"severity":3}'; }
            _entries_default='{"total":2,"database":{"rootId":42,"name":"Migraine log"},"entries":[{"id":1,"entryKey":null,"savedAt":"2026-10-07T09:00:00",'"$_n1"'"values":'"$_v1"'},{"id":2,"entryKey":null,"savedAt":"2026-10-10T09:00:00",'"$_n2"'"values":'"$_v2"'}]}'
            # #33197: tests can answer with the paged reply an API after #33197 sends.
            RESPONSE_BODY="${MOCK_ENTRIES_BODY:-$_entries_default}"
            # #33197 round 2: a database of MOCK_ENTRIES_WIDE entries, each carrying one value of
            # MOCK_ENTRY_VALUE_CHARS characters, paged as the API pages it. Asked for with
            # entryCharacters=B, the page holds the entries that fit in B, as the API's does;
            # without it, every entry is on the page, which is what an oversized reply looks like.
            # MOCK_ENTRIES_IGNORE_BUDGET=1 answers the first request as if no budget had been sent.
            if [[ -n "${MOCK_ENTRIES_WIDE:-}" ]]; then
                _len="${MOCK_ENTRY_VALUE_CHARS:-2000}"
                _per=$(( _len + 90 ))
                _count="$MOCK_ENTRIES_WIDE"
                _budget=""
                [[ "$URL" =~ entryCharacters=([0-9]+) ]] && _budget="${BASH_REMATCH[1]}"
                _seen_file="${TEST_TMPDIR:-/tmp}/mock-entries-seen"
                if [[ "${MOCK_ENTRIES_IGNORE_BUDGET:-}" == "1" && ! -f "$_seen_file" ]]; then
                    _budget=""; : > "$_seen_file"
                fi
                if [[ -n "$_budget" ]]; then
                    _count=$(( _budget / _per ))
                    (( _count < 1 )) && _count=1
                    (( _count > MOCK_ENTRIES_WIDE )) && _count="$MOCK_ENTRIES_WIDE"
                fi
                _value="$(printf '%*s' "$_len" '' | tr ' ' 'x')"
                _entries=""
                for (( _e = 1; _e <= _count; _e++ )); do
                    [[ -n "$_entries" ]] && _entries+=","
                    _entries+='{"id":'"$_e"',"entryKey":null,"savedAt":"2026-10-31T09:00:00","note":"Entry '"$_e"'.","values":{"body":"'"$_value"'","status":null}}'
                done
                _more=false; (( _count < MOCK_ENTRIES_WIDE )) && _more=true
                RESPONSE_BODY='{"total":'"$MOCK_ENTRIES_WIDE"',"page":1,"pageSize":'"$_count"',"hasMore":'"$_more"',"database":{"rootId":42,"name":"Wide"},"entries":['"$_entries"']}'
            fi
        fi
        ;;
    */api/databases/*/versions)
        HTTP_CODE="201"
        RESPONSE_BODY='{"database":{"rootId":42,"name":"Migraine log","version":2,"versions":2}}'
        ;;
    */api/databases/*/retire)
        HTTP_CODE="200"
        RESPONSE_BODY='{"entries":41}'
        ;;
    */api/databases/*/reinstate)
        HTTP_CODE="200"
        RESPONSE_BODY='{"entries":41}'
        ;;
    */api/databases/*)
        if [[ "$METHOD" == "PUT" ]]; then
            HTTP_CODE="200"
            RESPONSE_BODY='{"database":{"rootId":42,"name":"Headache log","version":1,"versions":1}}'
        else
            HTTP_CODE="200"
            RESPONSE_BODY='{"database":{"rootId":42,"name":"Migraine log","version":1,"versions":1,"entries":41,"entryKeyMode":"append","identityField":null,"visibility":"Private","matchHints":"migraine, headache"},"fields":[{"key":"severity","type":"number","retired":false},{"key":"triggers","type":"list","retired":false}]}'
        fi
        ;;
    */api/databases|*/api/databases\?*)
        if [[ "$METHOD" == "POST" ]]; then
            HTTP_CODE="201"
            RESPONSE_BODY='{"database":{"rootId":42,"name":"Migraine log","version":1,"versions":1}}'
        else
            HTTP_CODE="200"
            RESPONSE_BODY='[{"rootId":42,"name":"Migraine log","entries":41,"matchHints":"migraine, headache"},{"rootId":43,"name":"Expenses","entries":3,"matchHints":""}]'
        fi
        ;;
    */api/groups/mine)
        HTTP_CODE="200"
        RESPONSE_BODY='[{"id":1,"groupName":"Finance Team","ownerUserId":10},{"id":2,"groupName":"Engineering","ownerUserId":10}]'
        ;;
    */api/memories/search*)
        HTTP_CODE="200"
        RESPONSE_BODY='[{"id":1,"topic":"Test Result","content":"Found via search","memoryTier":"Operational","scope":"global","category":"Fact"}]'
        ;;
    */api/memories/startup*)
        # Per-URL override, same pattern as the auth endpoints above: write an HTTP code to
        # $TEST_TMPDIR/mock-override-startup-code to exercise the 401/402/403 branches of
        # session-start.sh, each of which speaks to the customer in different words (#31245).
        if [[ -f "${TEST_TMPDIR}/mock-override-startup-code" ]]; then
            HTTP_CODE="$(cat "${TEST_TMPDIR}/mock-override-startup-code")"
            RESPONSE_BODY='{"error":"overridden by the test"}'
        else
            HTTP_CODE="200"
            RESPONSE_BODY='[{"id":1,"topic":"Test Memory","content":"Test content","memoryTier":"Foundation","scope":"global","category":"Fact"}]'
        fi
        ;;
    */api/memories/*/visibility)
        HTTP_CODE="204"
        RESPONSE_BODY=''
        ;;
    */api/memories/*/perspectives)
        # A memory's full Perspectives (#36125), as GET /api/memories/{id}/perspectives answers
        # (#36124). A test writes an HTTP code to $TEST_TMPDIR/mock-override-perspectives-code and,
        # optionally, a body to mock-override-perspectives-body; without a body file the body is empty,
        # as the route's 404 is.
        if [[ -f "${TEST_TMPDIR:-/tmp}/mock-override-perspectives-code" ]]; then
            HTTP_CODE="$(cat "${TEST_TMPDIR}/mock-override-perspectives-code")"
            RESPONSE_BODY="$(cat "${TEST_TMPDIR}/mock-override-perspectives-body" 2>/dev/null || true)"
        else
            HTTP_CODE="200"
            RESPONSE_BODY='{"memoryId":12,"ready":true,"label":"Perspectives","synthesis":"One possibility is to plan ahead.","reflections":[{"position":"Teacher","mindset":"Hope","text":"First reflection."},{"position":"Coach","mindset":"Doubt","text":"Second reflection."}],"generatedAt":"2026-12-19T00:00:00Z","message":null}'
        fi
        ;;
    */api/memories/*/related)
        HTTP_CODE="200"
        RESPONSE_BODY='[{"id":2,"topic":"Related Memory","content":"Related content","memoryTier":"Operational","scope":"global","linkType":"related"}]'
        ;;
    */api/memories/*)
        if [[ "$METHOD" == "DELETE" ]]; then
            HTTP_CODE="204"
            RESPONSE_BODY=''
        else
            HTTP_CODE="200"
            RESPONSE_BODY='{"id":1,"topic":"Test Memory","content":"Test content","memoryTier":"Foundation","scope":"global","category":"Fact"}'
        fi
        ;;
    */api/memories)
        if [[ "$METHOD" == "POST" ]]; then
            HTTP_CODE="201"
            RESPONSE_BODY='{"id":99}'
        else
            HTTP_CODE="200"
            RESPONSE_BODY='[{"id":1,"topic":"Test Memory","content":"Test content","memoryTier":"Foundation","scope":"global","category":"Fact"}]'
        fi
        ;;
    */api/users/me/default-visibility)
        if [[ "$METHOD" == "PUT" ]]; then
            HTTP_CODE="204"
            RESPONSE_BODY=''
        else
            HTTP_CODE="200"
            # Tests can vary the stored default with MOCK_DEFAULT_VISIBILITY_BODY.
            _dvb_default='{"visibility":"Global","permissionGroupID":null}'
            RESPONSE_BODY="${MOCK_DEFAULT_VISIBILITY_BODY:-$_dvb_default}"
        fi
        ;;
    */api/sessions/active)
        HTTP_CODE="200"
        RESPONSE_BODY='[{"sessionId":"test-session","clientName":"claude-code","isActive":true}]'
        ;;
    */api/sessions)
        HTTP_CODE="201"
        RESPONSE_BODY=''
        ;;
esac

# Check for special test overrides via environment
if [[ -n "${MOCK_CURL_HTTP_CODE:-}" ]]; then
    HTTP_CODE="$MOCK_CURL_HTTP_CODE"
fi
if [[ -n "${MOCK_CURL_RESPONSE:-}" ]]; then
    RESPONSE_BODY="$MOCK_CURL_RESPONSE"
fi

# THE MOMENTS EACH FOUNDATION MEMORY IS SENT ON (#33480, DD-172), answered as the API answers them.
#
# The account's memories come from $TEST_TMPDIR/mock-moments.json when a test writes one: an array of
# memories, each Foundation memory carrying "moments", the names chosen for it (an empty list for
# none). Without it they are the startup body this mock would otherwise send (MOCK_CURL_RESPONSE or
# the default), with every Foundation memory chosen for conversation-start and every-message, which
# is exactly what migration 087 sets on every Foundation memory that exists at the release. So a test
# written before #33480 sees what it always saw, from the endpoints the plugin now asks.
#   GET /api/memories/foundation?moment=M   {moment,label,memories,count,characters,reportAboveCharacters,overReportedSize}
#   GET /api/memories/foundation/moments    {moments:[...],memories:[{id,moments}],reportAboveCharacters}
#   GET /api/memories/startup[?foundationMoment=M]   the startup set, its Foundation memories narrowed
#       to M, or without M to conversation-start or every-message (a plugin released before #33480)
# $TEST_TMPDIR/mock-override-foundation-<M>-code makes one moment's request answer that HTTP code.
_mm_src="${TEST_TMPDIR:-/tmp}/mock-moments.json"
# ONE jq PER ANSWER, WRITING STRAIGHT TO THE OUTPUT FILE, AND NONE WHERE NOTHING CHANGES. Codex's session
# start is held to a process count (codex-start-budget.bats), and this mock's processes are counted with
# the plugin's: a jq in a command substitution is two. A derived startup answer for conversation-start,
# every-message or no moment is the startup set unchanged (every Foundation memory has both), so it is
# sent as it is. _mm_written=1 when jq wrote the answer; a jq that fails leaves the old answer to be sent.
_mm_written=0
# jq over the account: the fixture file, or the derived startup set by here-string (no process).
_mm_jq() { if [[ "$_mm_derived" == true ]]; then jq "$@" <<<"$_mm_startup"; else jq "$@" "$_mm_src"; fi; }
_mm_prelude='def data: if $derived then (if type == "array" then map(if .memoryTier == "Foundation" then . + {moments: ["conversation-start","every-message"]} else . end) else error("not an array") end) else . end;
  def chars($s): (if ($s | length) == 0 then 0 else ([$s[] | (.topic | length) + (.content | length) + 5] | add) - 1 end);'
case "$URL" in
    */api/memories/foundation*|*/api/memories/startup*)
        if [[ "$HTTP_CODE" =~ ^2 && -n "$OUTPUT_FILE" ]]; then
            _mm_derived=false _mm_startup=""
            if [[ ! -f "$_mm_src" ]]; then
                # The startup set this mock sends: MOCK_CURL_RESPONSE, else the default startup body above.
                # Not RESPONSE_BODY, which for /api/memories/foundation is whatever route the case above
                # matched (the single-memory one).
                _mm_derived=true
                _mm_startup='[{"id":1,"topic":"Test Memory","content":"Test content","memoryTier":"Foundation","scope":"global","category":"Fact"}]'
                [[ -n "${MOCK_CURL_RESPONSE:-}" ]] && _mm_startup="$MOCK_CURL_RESPONSE"
            fi
            # #34281: MMRY's built-in directive on each moment's answer, as the API sends it from #34281 on;
            # only when MOCK_FOUNDATION_DIRECTIVE_TEXT is set, so a test written before it sees what it always saw.
            _mm_dir=""
            if [[ -n "${MOCK_FOUNDATION_DIRECTIVE_TEXT:-}" ]]; then
                _mm_dt="${MOCK_FOUNDATION_DIRECTIVE_TEXT//\\/\\\\}"; _mm_dt="${_mm_dt//\"/\\\"}"
                _mm_dir=',"directive":{"version":1,"label":"MMRY built-in directive (test mock)","text":"'"$_mm_dt"'","characters":'"${#MOCK_FOUNDATION_DIRECTIVE_TEXT}"',"readOnly":true,"suppliedBy":"Supplied by MMRY AI to every account. It cannot be edited or turned off."}'
            fi
            _mm_moment="" _mm_start=""
            _mm_re1='[?&]moment=([A-Za-z-]+)' _mm_re2='[?&]foundationMoment=([A-Za-z-]+)'
            [[ "$URL" =~ $_mm_re1 ]] && _mm_moment="${BASH_REMATCH[1]}"
            [[ "$URL" =~ $_mm_re2 ]] && _mm_start="${BASH_REMATCH[1]}"
            case "$URL" in
                */api/memories/foundation/moments*)
                    _mm_jq -c --argjson derived "$_mm_derived" "$_mm_prelude"'
                        data | [.[] | select(.memoryTier == "Foundation")] as $f
                        | def set($m): [$f[] | select(.moments | index($m))];
                        {moments: [("conversation-start","every-message","reload","before-shortening") as $m
                                   | set($m) as $s | {moment: $m, count: ($s | length), characters: chars($s), overReportedSize: (chars($s) > 57000)}],
                         memories: [$f[] | {id: .id, moments: .moments}], reportAboveCharacters: 57000}' \
                        > "$OUTPUT_FILE" 2>/dev/null && _mm_written=1
                    ;;
                */api/memories/foundation*)
                    if [[ -f "${TEST_TMPDIR:-/tmp}/mock-override-foundation-${_mm_moment}-code" ]]; then
                        HTTP_CODE="$(cat "${TEST_TMPDIR}/mock-override-foundation-${_mm_moment}-code")"
                        RESPONSE_BODY='{"error":"overridden by the test"}'
                    else
                        case "$_mm_moment" in
                            conversation-start|every-message|reload|before-shortening)
                                # The default account, derived, is known without jq: the one default memory
                                # for the two migrated moments, none for the others.
                                if [[ "$_mm_derived" == true && -z "${MOCK_CURL_RESPONSE:-}" ]]; then
                                    _mm_mem='{"id":1,"topic":"Test Memory","content":"Test content","memoryTier":"Foundation","scope":"global","category":"Fact"}'
                                    case "$_mm_moment" in
                                        conversation-start|every-message)
                                            printf '{"moment":"%s","label":"%s","memories":[%s],"count":1,"characters":27,"reportAboveCharacters":57000,"overReportedSize":false%s}' "$_mm_moment" "$_mm_moment" "$_mm_mem" "$_mm_dir" > "$OUTPUT_FILE" ;;
                                        *)
                                            printf '{"moment":"%s","label":"%s","memories":[],"count":0,"characters":0,"reportAboveCharacters":57000,"overReportedSize":false%s}' "$_mm_moment" "$_mm_moment" "$_mm_dir" > "$OUTPUT_FILE" ;;
                                    esac
                                    _mm_written=1
                                else
                                _mm_jq -c --argjson derived "$_mm_derived" --arg m "$_mm_moment" --arg dt "${MOCK_FOUNDATION_DIRECTIVE_TEXT:-}" "$_mm_prelude"'
                                    data | [.[] | select(.memoryTier == "Foundation" and (.moments | index($m))) | del(.moments)] as $s
                                    | chars($s) as $c
                                    | {moment: $m, label: $m, memories: $s, count: ($s | length), characters: $c,
                                       reportAboveCharacters: 57000, overReportedSize: ($c > 57000)}
                                    + (if $dt == "" then {} else {directive: {version: 1, label: ("MMRY" + ([39] | implode) + "s built-in directive"), text: $dt,
                                       characters: ($dt | length), readOnly: true, suppliedBy: "Supplied by MMRY AI to every account. It cannot be edited or turned off."}} end)' \
                                    > "$OUTPUT_FILE" 2>/dev/null && _mm_written=1
                                fi
                                ;;
                            *)
                                HTTP_CODE="400"
                                RESPONSE_BODY='{"errors":{"moment":["Name one of the moments: conversation-start, every-message, reload, before-shortening."]}}'
                                ;;
                        esac
                    fi
                    ;;
                */api/memories/startup*)
                    if [[ "$_mm_derived" == false || ( -n "$_mm_start" && "$_mm_start" != conversation-start && "$_mm_start" != every-message ) ]]; then
                        _mm_jq -c --argjson derived "$_mm_derived" --arg m "$_mm_start" "$_mm_prelude"'
                            data | [.[] | select(.memoryTier != "Foundation"
                                          or (if $m == "" then ((.moments | index("conversation-start")) or (.moments | index("every-message")))
                                              else (.moments | index($m)) end)) | del(.moments)]' \
                            > "$OUTPUT_FILE" 2>/dev/null && _mm_written=1
                    fi
                    ;;
            esac
        fi
        ;;
esac

# Write response body to output file if specified (unless a moment answer above already did)
if [[ -n "$OUTPUT_FILE" && "$_mm_written" != 1 ]]; then
    printf '%s' "$RESPONSE_BODY" > "$OUTPUT_FILE"
fi

# Write HTTP code to stdout if -w format requested
if [[ "$WRITE_OUT" == "%{http_code}" ]]; then
    printf '%s' "$HTTP_CODE"
fi

exit 0
