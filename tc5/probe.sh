. "$RUNS/tc5/lib.sh"
echo "the runner's own: $(loc)"; sw_vers; command -v tr; bash --version | head -1
echo "--- A. tr alone, by locale"
for l in runner red terminal langc none allc; do ( use $l; printf 'x\377y' | tr '\377' '\000' > /tmp/t 2>/tmp/e; rc=$?; echo "A $l | $(loc) | rc=$rc | $(cat /tmp/e) | $(od -An -c /tmp/t | tr -s ' ')" ); done
env | sed -n 's/^\(LC_[A-Z]*\)=.*/the runner exports \1/p'
echo "--- B. does a function's local LC_ALL=C reach a child"
for l in runner red terminal; do ( use $l; f() { local LC_ALL=C; /usr/bin/env | grep '^LC_ALL=' || echo 'child sees no LC_ALL'; }; echo "B $l | $(loc) | $(f)" ); done
echo "--- C. each step of the hook, instrumented, released 2.27.1"
H="$PROD/mmry/hooks-handlers/userpromptsubmit-foundation.sh"; cp "$H" /tmp/hook.orig
cat > /tmp/ins <<'I'
    { echo "hook sees LANG=${LANG-<unset>} LC_ALL=${LC_ALL-<unset>}"
      if [[ -d "$_fnd_snap" ]]; then echo "step 1 directory check: FAILS"; else echo "step 1 directory check: ok"; fi
      mmry_foundation_restore_nul "$content" > "$_fnd_snaptmp.t"; echo "step 2 restore_nul: rc=$? wrote $(wc -c < "$_fnd_snaptmp.t") of ${_act_bytes} bytes"
      mv -f "$_fnd_snaptmp.t" "$_fnd_snap.t"; echo "step 3 rename: rc=$?"
      [[ -f "$_fnd_snap.t" ]]; echo "step 4 regular file: rc=$?"; rm -f "$_fnd_snap.t"; } >> /tmp/tc5-trace 2>&1
I
n=$(grep -n 'if \[\[ ! -d "\$_fnd_snap" \]\]' "$H" | cut -d: -f1); [ -n "$n" ] || { echo "no place to instrument"; exit 1; }
sed -i '' "$((n-1))r /tmp/ins" "$H"; bash -n "$H"
for l in runner red terminal langc none allc; do rm -f /tmp/tc5-trace; rep "C instrumented" $l 1 "$T"; sed 's/^/   trace: /' /tmp/tc5-trace; done
cp /tmp/hook.orig "$H"
echo "--- D. released 2.27.1 untouched, then the new test without the fix, then with it"
for l in red terminal runner langc none; do rep "D released" $l 5 "$T"; done
