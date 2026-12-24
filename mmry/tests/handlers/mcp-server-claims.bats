#!/usr/bin/env bats
# mcp-server-claims.bats - a Codex member claims, releases and lists Formation areas with its own
# tools (#36031, test cases 1 to 3).
#
# Split out of mcp-server.bats, which past 64000 bytes would hang bats on Windows
# (structural/test-file-size.bats). The harness is the one mcp-server.bats uses: the server driven
# with JSON-RPC lines on stdin as Codex drives it, against a fake curl that records each request
# (method, URL, body) and answers by route. Only the claims routes are answered here; any other
# request is a 404 and still recorded, so a test that counts the requests sees it.
#
# The tool list, the annotations and the no-prompt rule for these tools stay in mcp-server.bats,
# with every other tool's.

load '../helpers/test-helper'

setup() {
    BIN="$TEST_TMPDIR/fake-bin"
    mkdir -p "$BIN" "$TEST_TMPDIR/codexhome" "$TEST_TMPDIR/proj"
    export REQLOG="$TEST_TMPDIR/requests.log"
    : > "$REQLOG"
    cat > "$BIN/curl" <<'FAKECURL'
#!/usr/bin/env bash
# A fake MMRY AI. Logs "METHOD URL BODY" per request; answers by route.
out=""; method="GET"; body=""; url=""; prev=""
for arg in "$@"; do
    case "$prev" in
        -o) out="$arg" ;;
        -X) method="$arg" ;;
        --data-binary) [[ "$arg" == @* ]] && body="$(cat "${arg#@}")" || body="$arg" ;;
        -d) body="$arg" ;;
    esac
    case "$arg" in http://*|https://*) url="$arg" ;; esac
    prev="$arg"
done
printf '%s %s %s\n' "$method" "$url" "$body" >> "$REQLOG"
code=200; resp='{}'
case "$method $url" in
    # The claims routes formation-claim.sh uses. Each answer can be set by a test, and a claim's
    # status too, so a refusal can be answered with the service's own words.
    "POST "*/api/formations/*/claims) code="${FAKE_CLAIM_CODE:-201}"; resp='{"claimId":9,"isNew":true,"overlaps":[]}'
        [[ -n "${FAKE_CLAIM_BODY+set}" ]] && resp="$FAKE_CLAIM_BODY" ;;
    "GET "*/api/formations/*/claims"?"*) resp='[]'
        [[ -n "${FAKE_CLAIMS_BODY+set}" ]] && resp="$FAKE_CLAIMS_BODY" ;;
    "DELETE "*/api/formations/*/claims/*) code="${FAKE_RELEASE_CODE:-204}"; resp=''
        [[ -n "${FAKE_RELEASE_BODY+set}" ]] && resp="$FAKE_RELEASE_BODY" ;;
    *) code=404; resp='{"error":"no fake route"}' ;;
esac
[[ -n "$out" ]] && printf '%s' "$resp" > "$out"
printf '%s' "$code"
exit 0
FAKECURL
    chmod +x "$BIN/curl"
    export PATH="$BIN:$PATH"
    export MMRY_HOST=codex CODEX_HOME="$TEST_TMPDIR/codexhome"
    export MMRY_API_KEY="fake-key" MMRY_API_URL="http://fake.invalid" MMRY_AUTH_METHOD="apikey"
    export MMRY_NO_SELF_UPDATE=1
    unset MMRY_CONFIG_FILE CODEX_SESSION_ID CODEX_THREAD_ID CLAUDE_SESSION_ID CLAUDE_CODE_SESSION_ID
    SERVER="$PLUGIN_ROOT/hooks-handlers/mcp-server.sh"
}

# Feed the server one JSON-RPC message per argument; the answers land in $output.
mcp() {
    run bash -c 'printf "%s\n" "$@" | bash "$0"' "$SERVER" "$@"
}

# A tools/call request. $1 id, $2 tool, $3 arguments JSON, $4 _meta JSON (optional).
call() {
    local meta="${4:-}"
    if [[ -n "$meta" ]]; then
        printf '{"jsonrpc":"2.0","id":%s,"method":"tools/call","params":{"name":"%s","arguments":%s,"_meta":%s}}' "$1" "$2" "$3" "$meta"
    else
        printf '{"jsonrpc":"2.0","id":%s,"method":"tools/call","params":{"name":"%s","arguments":%s}}' "$1" "$2" "$3"
    fi
}

# The answer with id $1, from $output.
answer() { printf '%s\n' "$output" | jq -c --argjson i "$1" 'select(.id == $i)'; }
text_of() { answer "$1" | jq -r '.result.content[0].text'; }
is_error() { answer "$1" | jq -r '.result.isError'; }

# ---------------------------------------------------------------------------------------------
# formation_claim, formation_release and formation_claims run formation-claim.sh, the handler the
# Claude Code /mmry:formation claim command runs, so the request goes out with this conversation's
# plugin membership (its session id and the formation recorded for it here) and the answer is the
# handler's own sentences. Where the same answer reaches both hosts, the Codex text is compared
# with what the handler prints on Claude Code for the same reply, so "word for word" is checked,
# not assumed.
# ---------------------------------------------------------------------------------------------

# formation-claim.sh run as Claude Code runs it, for conversation conv-A, against the same fake.
_cc_claim() {
    mkdir -p "$TEST_TMPDIR/claudecfg"
    env -u MMRY_HOST -u CODEX_HOME -u CODEX_SESSION_ID -u CODEX_THREAD_ID \
        CLAUDE_CONFIG_DIR="$TEST_TMPDIR/claudecfg" CLAUDE_CODE_SESSION_ID=conv-A \
        bash "$PLUGIN_ROOT/hooks-handlers/formation-claim.sh" "$@" 2>&1 </dev/null
}

@test "36031 TC1: formation_claim declares the area with this conversation's membership and names it" {
    printf '77\n' > "$TMPDIR/.mmry-formation-conv-A"
    mcp '{"jsonrpc":"2.0","id":2,"method":"tools/list"}' \
        "$(call 3601 formation_claim '{"area":"src/Billing","repository":"mmry-plugin"}' '{"sessionId":"conv-A"}')"
    # The tool is offered, and takes the area it declares.
    [ "$(answer 2 | jq -r '.result.tools[] | select(.name == "formation_claim") | .inputSchema.required | index("area") != null')" = "true" ] \
        || { echo "formation_claim is not offered with a required area"; return 1; }
    [ "$(is_error 3601)" = "false" ] || { text_of 3601; return 1; }
    [ "$(text_of 3601 | tr -d '\r')" = $'Declared mmry-plugin :: src/Billing in formation 77.\nNobody else has declared an overlapping area.' ] \
        || { text_of 3601; return 1; }
    # One request, to the formation recorded for THIS conversation, carrying its session id.
    [ "$(grep -c . "$REQLOG")" -eq 1 ] || { cat "$REQLOG"; return 1; }
    local line body
    line="$(head -1 "$REQLOG")"
    [[ "$line" == "POST http://fake.invalid/api/formations/77/claims "* ]] || { echo "$line"; return 1; }
    body="${line#POST http://fake.invalid/api/formations/77/claims }"
    [ "$(jq -c '{sessionId, repository, pathPrefix}' <<< "$body")" = '{"sessionId":"conv-A","repository":"mmry-plugin","pathPrefix":"src/Billing"}' ] \
        || { echo "$body"; return 1; }
}

@test "36031 TC1: claiming an area another member holds answers with the holder named, word for word as on Claude Code" {
    printf '77\n' > "$TMPDIR/.mmry-formation-conv-A"
    export FAKE_CLAIM_BODY='{"claimId":10,"isNew":true,"overlaps":[{"otherMemberId":58044,"otherRepository":"mmry-plugin","otherPathPrefix":"src"}]}'
    mcp "$(call 3602 formation_claim '{"area":"src/Billing","repository":"mmry-plugin"}' '{"sessionId":"conv-A"}')"
    local codex claude
    codex="$(text_of 3602 | tr -d '\r')"
    [[ "$codex" == *$'This overlaps 1 declared area(s):\n  member 58044  mmry-plugin :: src'* ]] || { echo "$codex"; return 1; }
    claude="$(_cc_claim src/Billing mmry-plugin | tr -d '\r')"
    [ "$codex" = "$claude" ] || { printf 'codex:\n%s\nclaude code:\n%s\n' "$codex" "$claude"; return 1; }

    # A claim the service refuses: its own sentence, whole, and the same on both hosts.
    local said='This member already holds 50 areas in this formation, which is the most one member can hold. Release one first.'
    export FAKE_CLAIM_CODE=400 FAKE_CLAIM_BODY="{\"message\":\"${said}\",\"claimed\":0}"
    mcp "$(call 3603 formation_claim '{"area":"src/Billing","repository":"mmry-plugin"}' '{"sessionId":"conv-A"}')"
    [ "$(is_error 3603)" = "true" ] || { text_of 3603; return 1; }
    codex="$(text_of 3603 | tr -d '\r')"
    [ "$codex" = "The server refused the area, and nothing was declared. ${said}" ] || { echo "$codex"; return 1; }
    claude="$(_cc_claim src/Billing mmry-plugin | tr -d '\r')"
    [ "$codex" = "$claude" ] || { printf 'codex:\n%s\nclaude code:\n%s\n' "$codex" "$claude"; return 1; }
}

@test "36031 TC2: formation_release releases the area this conversation holds and names it" {
    printf '77\n' > "$TMPDIR/.mmry-formation-conv-A"
    mcp "$(call 3604 formation_release '{"claim_id":9}' '{"sessionId":"conv-A"}')"
    [ "$(is_error 3604)" = "false" ] || { text_of 3604; return 1; }
    [ "$(text_of 3604 | tr -d '\r')" = "Released area 9. It no longer collides with anybody, and nobody was notified: a release is not news." ] \
        || { text_of 3604; return 1; }
    [ "$(grep -c . "$REQLOG")" -eq 1 ] || { cat "$REQLOG"; return 1; }
    grep -qx 'DELETE http://fake.invalid/api/formations/77/claims/9?sessionId=conv-A ' "$REQLOG" || { cat "$REQLOG"; return 1; }
}

@test "36031 TC2: a release the service refuses is reported in its words and as still held" {
    printf '77\n' > "$TMPDIR/.mmry-formation-conv-A"
    local said='This session holds no live area with that id in this formation.'
    export FAKE_RELEASE_CODE=400 FAKE_RELEASE_BODY="{\"message\":\"${said}\",\"released\":0}"
    mcp "$(call 3605 formation_release '{"claim_id":12}' '{"sessionId":"conv-A"}')"
    [ "$(is_error 3605)" = "true" ] || { text_of 3605; return 1; }
    [ "$(text_of 3605 | tr -d '\r')" = "Nothing was released. ${said}" ] || { text_of 3605; return 1; }
    [ "$(text_of 3605 | tr -d '\r')" = "$(_cc_claim --release 12 | tr -d '\r')" ] || return 1
}

@test "36031 TC3: formation_claims lists every claimed area with its holder, as the service returns them" {
    printf '77\n' > "$TMPDIR/.mmry-formation-conv-A"
    export FAKE_CLAIMS_BODY='[{"claimId":9,"memberId":58046,"repository":"mmry-plugin","pathPrefix":"docs"},{"claimId":12,"memberId":58044,"repository":"mmry","pathPrefix":"src/Billing"}]'
    mcp "$(call 3606 formation_claims '{}' '{"sessionId":"conv-A"}')"
    [ "$(is_error 3606)" = "false" ] || { text_of 3606; return 1; }
    local want
    want=$'Declared areas in formation 77:\n\n  9  member 58046  mmry-plugin :: docs\n  12  member 58044  mmry :: src/Billing\n\nRelease one of your own with the mmry_plugin formation_release tool with claim_id. Leaving the formation\nreleases all of yours on its own.'
    [ "$(text_of 3606 | tr -d '\r')" = "$want" ] || { text_of 3606; return 1; }
    [ "$(grep -c . "$REQLOG")" -eq 1 ] || { cat "$REQLOG"; return 1; }
    grep -qx 'GET http://fake.invalid/api/formations/77/claims?sessionId=conv-A ' "$REQLOG" || { cat "$REQLOG"; return 1; }
}

@test "36031 TC3: an empty Formation is answered with the no-claims sentence, word for word as on Claude Code" {
    printf '77\n' > "$TMPDIR/.mmry-formation-conv-A"
    export FAKE_CLAIMS_BODY='[]'
    mcp "$(call 3607 formation_claims '{}' '{"sessionId":"conv-A"}')"
    [ "$(is_error 3607)" = "false" ] || { text_of 3607; return 1; }
    [ "$(text_of 3607 | tr -d '\r')" = "No declared areas came back for formation 77. Either nobody has declared one, or this session is no longer a current member of it." ] \
        || { text_of 3607; return 1; }
    [ "$(text_of 3607 | tr -d '\r')" = "$(_cc_claim --list | tr -d '\r')" ] || return 1
}

@test "36031: an area or a claim id the handler cannot take is refused before anything is sent" {
    printf '77\n' > "$TMPDIR/.mmry-formation-conv-A"
    mcp "$(call 3610 formation_claim '{}' '{"sessionId":"conv-A"}')" \
        "$(call 3611 formation_claim '{"area":"--list"}' '{"sessionId":"conv-A"}')" \
        "$(call 3612 formation_claim '{"area":"--release"}' '{"sessionId":"conv-A"}')" \
        "$(call 3613 formation_release '{"claim_id":"nine"}' '{"sessionId":"conv-A"}')" \
        "$(call 3614 formation_release '{}' '{"sessionId":"conv-A"}')"
    local i
    for i in 3610 3611 3612 3613 3614; do
        [ "$(is_error $i)" = "true" ] || { echo "call $i was not refused: $(text_of $i)"; return 1; }
        [[ "$(text_of $i)" == "Nothing was done: "* ]] || { echo "call $i: $(text_of $i)"; return 1; }
    done
    [[ "$(text_of 3610)" == *"area is required"* ]] || { text_of 3610; return 1; }
    # #36031: the CMO's wording for an area that begins with - (cmo/tone-sweep-143-771.md, replacement A), exact.
    [ "$(text_of 3611)" = "Nothing was done: Enter a repository path such as src/Billing. Paths here can't start with a hyphen." ] || { text_of 3611; return 1; }
    [ "$(text_of 3612)" = "Nothing was done: Enter a repository path such as src/Billing. Paths here can't start with a hyphen." ] || { text_of 3612; return 1; }
    [[ "$(text_of 3613)" == *"claim_id must be a positive whole number"* ]] || { text_of 3613; return 1; }
    [[ "$(text_of 3614)" == *"claim_id is required"* ]] || { text_of 3614; return 1; }
    [ ! -s "$REQLOG" ] || { cat "$REQLOG"; return 1; }
}

@test "36031: a claim, release or list that names no conversation is refused, never guessed, and sends nothing" {
    export CODEX_SESSION_ID="inherited-from-somewhere"
    printf '77\n' > "$TMPDIR/.mmry-formation-inherited-from-somewhere"
    mcp "$(call 3615 formation_claim '{"area":"src"}')" \
        "$(call 3616 formation_release '{"claim_id":9}')" \
        "$(call 3617 formation_claims '{}')"
    local i
    for i in 3615 3616 3617; do
        [ "$(is_error $i)" = "true" ] || { echo "call $i was not refused"; return 1; }
        [[ "$(text_of $i)" == *"did not say which conversation"* ]] || { echo "call $i: $(text_of $i)"; return 1; }
    done
    [ ! -s "$REQLOG" ]
}

@test "36031: on Codex the claim handler's own pointers name the tools, never the script; Claude Code keeps its commands" {
    local codex claude
    codex="$(MMRY_HOST=codex bash -c 'source "$1/hooks-handlers/lib-host.sh"
        mmry_host_formation_ref claim --list; echo
        mmry_host_formation_ref claim "--release <id>"; echo
        mmry_host_formation_ref claim "\"src/Billing\""; echo
        mmry_host_formation_ref claim "\"<path>\" \"<repository>\""; echo' _ "$PLUGIN_ROOT")"
    [ "$codex" = "the mmry_plugin formation_claims tool
the mmry_plugin formation_release tool with claim_id
the mmry_plugin formation_claim tool with area
the mmry_plugin formation_claim tool with area and repository" ] || { echo "$codex"; return 1; }
    [[ "$codex" != *"formation-claim.sh"* ]] || return 1
    claude="$(env -u MMRY_HOST -u CODEX_HOME bash -c 'source "$1/hooks-handlers/lib-host.sh"
        mmry_host_formation_ref claim --list; echo
        mmry_host_formation_ref claim "--release <id>"; echo' _ "$PLUGIN_ROOT")"
    [ "$claude" = "/mmry:formation claim --list
/mmry:formation claim --release <id>" ] || { echo "$claude"; return 1; }
}
