#!/usr/bin/env bash
# memory_load with many memories, at three commits, each with a time limit. Usage: mac-load.sh <folder holding base, old, new>
root="$1"; T="$(mktemp -d)"; mkdir -p "$T/plain" "$T/strict"
sed -n "/FAKECURL'/,/^FAKECURL/p" "$root/new/mmry/tests/handlers/mcp-server-long-answers.bats" | sed '1d;$d' > "$T/plain/curl"
cp "$T/plain/curl" "$T/strict/curl"
REAL_JQ="$(command -v jq)"; export REAL_JQ JQ_FAULT="$T/none" BODY_FILE="$T/body" SENT="$T/sent"
sed -n "/<<'JQ'/,/^JQ/p" "$root/new/mmry/tests/handlers/mcp-server-long-answers.bats" | sed '1d;$d' > "$T/strict/jq"; chmod +x "$T"/*/*
bash --version | head -1; uname -s; wc -l "$T"/plain/curl "$T"/strict/jq | head -2
export MMRY_HOST=codex MMRY_API_KEY=fake-key MMRY_API_URL=http://fake.invalid MMRY_AUTH_METHOD=apikey MMRY_NO_SELF_UPDATE=1
body() { python3 - "$1" "$2" "$3" > "$T/body" <<'P'
import json,sys
n,size,kind=int(sys.argv[1]),int(sys.argv[2]),sys.argv[3]
t='He said "the key is in C:\\loft" and left a caf\u00e9 note \U0001F600. ' if kind=='mixed' else 'He said the key is in the loft and left a plain little note there. '
c=(t*(size//len(t)+1))[:size]
print(json.dumps([dict(id=i+1,memoryTier="Operational",scope="backend",topic=f"Loft {i+1}",content=c) for i in range(n)],ensure_ascii=False))
P
}
limited() { # seconds, then the command; 142 when it ran out of time
  perl -e 'my $s=shift; my $p=fork; if(!$p){setpgrp(0,0); exec @ARGV} $SIG{ALRM}=sub{kill "KILL",-$p; waitpid $p,0; exit 142}; alarm $s; waitpid $p,0; exit($?>>8)' "$@"; }
LOAD='{"jsonrpc":"2.0","id":7,"method":"tools/call","params":{"name":"memory_load","arguments":{},"_meta":{"sessionId":"conv-A"}}}'
for shape in "10 1000 mixed" "50 300 mixed" "50 1000 plain" "50 1000 mixed" "50 3000 mixed"; do
  body $shape
  for jq in plain strict; do for h in base old new; do
    export CODEX_HOME="$T/home-$RANDOM$RANDOM" HOME="$T/h-$RANDOM$RANDOM"; mkdir -p "$CODEX_HOME" "$HOME"
    s=$SECONDS
    printf '%s\n{"jsonrpc":"2.0","id":99,"method":"ping"}\n' "$LOAD" > "$T/ask"
    PATH="$T/$jq:$PATH" limited "${LIMIT:-60}" bash -c 'bash "$1" < "$2" > "$3" 2> "$4"' x "$root/$h/mmry/hooks-handlers/mcp-server.sh" "$T/ask" "$T/out" "$T/err"; code=$?
    echo "LOAD $shape, jq $jq, $h: $((SECONDS - s)) s, exit $code, answered $(grep -c '"id":7' "$T/out"), loaded $(grep -o 'loaded [0-9]* memories' "$T/out" | head -1), ping $(grep -c '"id":99' "$T/out")"
  done; done
done
