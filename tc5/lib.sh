# Sourced. $PROD is the product checkout. Prints only LANG and LC_ALL, never the environment.
loc() { echo "LANG=${LANG-<unset>} LC_ALL=${LC_ALL-<unset>} LC_CTYPE=${LC_CTYPE-<unset>}"; }
use() { case "$1" in
  runner) ;;                                                     # as GitHub's Mac sets it
  red) unset LC_ALL ;;                                           # as the red runs did, nothing else changed
  terminal) unset LC_ALL LC_CTYPE; export LANG=en_US.UTF-8 ;;    # as a Mac's Terminal sets it
  langc) unset LC_ALL LC_CTYPE; export LANG=C ;;
  none) unset LC_ALL LC_CTYPE LANG ;;                            # as an app started from the Dock
  allc) export LC_ALL=C ;;
esac; }
T='by-reference copy'
# rep <label> <locale> <times> [bats filter]: runs the one file that many times, counts passes.
rep() { ( use "$2"; cd "$PROD/mmry/tests"; p=0; f=0
  for (( n = 0; n < $3; n++ )); do
    if ./libs/bats-core/bin/bats ${4:+-f "$4"} handlers/foundation-31597-edges.bats > /tmp/o 2>&1 && grep -q '^ok .*by-reference copy holds' /tmp/o; then p=$((p+1)); else f=$((f+1)); cp /tmp/o /tmp/bad; fi
  done
  echo "RESULT $1 | $2 | $(loc) | pass $p fail $f"
  [ $f -eq 0 ] || { grep -q '^not ok' /tmp/bad && grep -A4 '^not ok' /tmp/bad || tail -5 /tmp/bad; } | cut -c1-330 ) || true; }
