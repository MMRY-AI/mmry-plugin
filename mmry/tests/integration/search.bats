#!/usr/bin/env bats
# search.bats — Store memory and search by keyword (live API).

load '../helpers/test-helper'

INTEGRATION_URL="https://mnemo-integration-d8h6bzh2bxgrc3e4.westus3-01.azurewebsites.net"

_api() {
    local method="$1" path="$2" body="${3:-}"
    local curl_args=(-s -w '\n%{http_code}' --connect-timeout 10 --max-time 25
        -X "$method"
        -H "X-Api-Key: ${MMRY_INTEGRATION_API_KEY}"
        -H "Content-Type: application/json")
    [[ -n "$body" ]] && curl_args+=(-d "$body")
    curl "${curl_args[@]}" "${INTEGRATION_URL}${path}"
}

@test "search: create memory with unique keyword" {
    [[ -z "${MMRY_INTEGRATION_API_KEY:-}" ]] && skip "No API key"
    local keyword="BATSUnique$(date +%s)"
    echo "$keyword" > "$BATS_FILE_TMPDIR/search_keyword"
    local response
    response="$(_api POST "/api/memories" "{\"memoryTier\":\"Momentary\",\"category\":\"Fact\",\"scope\":\"test\",\"topic\":\"${keyword}\",\"content\":\"Searchable content with ${keyword}\"}")"
    local code
    code="$(echo "$response" | tail -1)"
    local body
    body="$(echo "$response" | sed '$d')"
    [[ "$code" == "201" ]]

    # Save memory ID for cleanup
    if command -v jq &>/dev/null; then
        echo "$(echo "$body" | jq -r '.id')" > "$BATS_FILE_TMPDIR/search_memory_id"
    else
        echo "$(echo "$body" | grep -o '"id":[0-9]*' | head -1 | sed 's/"id"://')" > "$BATS_FILE_TMPDIR/search_memory_id"
    fi
}

@test "search: find memory by keyword" {
    [[ -z "${MMRY_INTEGRATION_API_KEY:-}" ]] && skip "No API key"
    [[ ! -f "$BATS_FILE_TMPDIR/search_keyword" ]] && skip "No keyword"
    local keyword
    keyword="$(cat "$BATS_FILE_TMPDIR/search_keyword")"
    local response
    response="$(_api GET "/api/memories/search?q=${keyword}")"
    local code
    code="$(echo "$response" | tail -1)"
    local body
    body="$(echo "$response" | sed '$d')"
    [[ "$code" == "200" ]]
    [[ "$body" == *"$keyword"* ]]
}

# THE NEXT TWO ARE ONE CLAIM IN TWO STATES (#35664). That a question nothing matches is answered [] is a promise
# of word search. With search by meaning on, the service answers the nearest of the account's own memories, each
# once and at most 50. The runner says which state the service is in: MNEMO_TEST_SEARCH_MEANING=on, as the API
# suite does; anything else is words only.
@test "search: no results returns empty array (search by words)" {
    [[ "${MNEMO_TEST_SEARCH_MEANING:-}" == "on" ]] && skip "Search by meaning is declared on: an answer to every question is right there"
    [[ -z "${MMRY_INTEGRATION_API_KEY:-}" ]] && skip "No API key"
    local response
    response="$(_api GET "/api/memories/search?q=XYZNonExistentKeyword99999")"
    local code
    code="$(echo "$response" | tail -1)"
    local body
    body="$(echo "$response" | sed '$d')"
    [[ "$code" == "200" ]]
    [[ "$body" == "[]" ]] || { echo "words only should answer []; if search by meaning is on there, run with MNEMO_TEST_SEARCH_MEANING=on"; return 1; }
}

@test "search: a question nothing matches is answered from this account only (search by meaning)" {
    [[ "${MNEMO_TEST_SEARCH_MEANING:-}" == "on" ]] || skip "Search by meaning is not declared on (MNEMO_TEST_SEARCH_MEANING=on)"
    [[ -z "${MMRY_INTEGRATION_API_KEY:-}" ]] && skip "No API key"
    local response body ids id until_s=$(( $(date +%s) + 90 ))
    # An account with no older memory answers once the one saved above has its vector, which may take a minute.
    while :; do
        response="$(_api GET "/api/memories/search?q=XYZNonExistentKeyword99999")"
        [[ "$(echo "$response" | tail -1)" == "200" ]] || return 1
        body="$(echo "$response" | sed '$d')"
        ids="$(echo "$body" | grep -o '"id":[0-9]*' | sed 's/"id"://' || true)"
        [[ -n "$ids" ]] && break
        (( $(date +%s) < until_s )) || break
        sleep 3
    done
    [[ -n "$ids" ]] || { echo "search by meaning is declared on, and nothing was answered"; return 1; }
    (( $(echo "$ids" | wc -l) <= 50 )) || { echo "more than 50 were answered"; return 1; }
    [[ -z "$(echo "$ids" | sort | uniq -d)" ]] || { echo "a memory was answered twice"; return 1; }
    # The first three are read back with this account's key: 200, which another account's memory never is.
    for id in $(echo "$ids" | head -3); do
        [[ "$(_api GET "/api/memories/${id}" | tail -1)" == "200" ]] || { echo "memory ${id} is not this account's"; return 1; }
    done
}

# Cleanup
teardown_file() {
    if [[ -n "${MMRY_INTEGRATION_API_KEY:-}" && -f "$BATS_FILE_TMPDIR/search_memory_id" ]]; then
        local mid
        mid="$(cat "$BATS_FILE_TMPDIR/search_memory_id")"
        _api DELETE "/api/memories/${mid}" > /dev/null 2>&1 || true
    fi
}
