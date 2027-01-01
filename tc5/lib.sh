# Sourced. $PROD is the product checkout. Prints only LANG and LC_ALL, never the environment.
loc() { echo "LANG=${LANG-<unset>} LC_ALL=${LC_ALL-<unset>}"; }
use() { case "$1" in
  runner) ;;                                            # as GitHub's Mac sets it
  terminal) unset LC_ALL; export LANG=en_US.UTF-8 ;;    # as a Mac's Terminal sets it, and the red runs
  langc) unset LC_ALL; export LANG=C ;;
  none) unset LC_ALL LANG ;;
  exported) export LANG=en_US.UTF-8 LC_ALL=en_US.UTF-8 ;;
esac; }
T='by-reference copy'
# rep <label> <locale> <times> [bats filter]: runs the one file that many times, counts passes.
rep() { ( use "$2"; cd "$PROD/mmry/tests"; p=0; f=0
  for (( n = 0; n < $3; n++ )); do
    if ./libs/bats-core/bin/bats ${4:+-f "$4"} handlers/foundation-31597-edges.bats > /tmp/o 2>&1 && grep -q '^ok .*by-reference copy holds' /tmp/o; then p=$((p+1)); else f=$((f+1)); cp /tmp/o /tmp/bad; fi
  done
  echo "RESULT $1 | $2 | $(loc) | pass $p fail $f"
  [ $f -eq 0 ] || grep -A4 '^not ok' /tmp/bad | cut -c1-330 ) || true; }
