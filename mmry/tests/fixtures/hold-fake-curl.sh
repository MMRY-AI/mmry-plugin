#!/usr/bin/env bash
# A fake MMRY AI for the hold specs (#34465). Records "METHOD URL" in $FAKE_URL_LOG and answers the
# hold routes with $FAKE_HOLD_CODE (200) and $FAKE_HOLD_BODY ({}), the transmission read with $FAKE_TX
# ([]); anything else is 200 {}.
out=""; method="GET"; url=""; prev=""
for arg in "$@"; do
    case "$prev" in -o) out="$arg" ;; -X) method="$arg" ;; esac
    case "$arg" in http://*|https://*) url="$arg" ;; esac
    prev="$arg"
done
[[ -n "${FAKE_URL_LOG:-}" ]] && printf '%s %s\n' "$method" "$url" >> "$FAKE_URL_LOG"
code=200
resp='{}'
case "$method $url" in
    "POST "*/api/sessions) code=201; resp='' ;;
    "GET "*/transmissions/sent*) resp='{"formationId":4242,"member":true,"messages":[]}' ;;
    "GET "*/transmissions*) resp="${FAKE_TX:-[]}" ;;
    "GET "*/api/formations/*) resp="${FAKE_ROSTER_BODY:-}"; [[ -n "$resp" ]] || resp='{}' ;;
    "PUT "*/members/*/hold*|"DELETE "*/members/*/hold*)
        code="${FAKE_HOLD_CODE:-200}"
        resp="${FAKE_HOLD_BODY:-}"
        [[ -n "$resp" ]] || resp='{}'
        ;;
esac
[[ -n "$out" ]] && printf '%s' "$resp" > "$out"
printf '%s' "$code"
exit 0
