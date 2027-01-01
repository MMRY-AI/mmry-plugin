#!/usr/bin/env bash
# Independent QA: mmry_foundation_restore_nul of the head before (old) and of the new head, the same texts, in four settings of the language.
# Every byte is compared with what perl makes of it. Usage: nul.sh <old mmry> <new mmry>
T="$(mktemp -d)"; export HOME="$T" MMRY_TMPDIR="$T" TMPDIR="$T" MMRY_CONFIG_FILE="$T/c.json"; printf '{"apiUrl":"http://localhost:1","authMethod":"apikey","apiKey":"k"}' > "$MMRY_CONFIG_FILE"
perl -e 'binmode STDOUT; print "plain";' > "$T/i1"; perl -e 'binmode STDOUT; print "a\xffb\n\n";' > "$T/i2"; perl -e 'binmode STDOUT; print "\xff" x 3;' > "$T/i3"
perl -e 'binmode STDOUT; print "Jos\xc3\xa9 \xe6\x97\xa5\xf0\x9f\xa6\x80 \xff tab\t \\377 %s \xc3\xbf\n";' > "$T/i4"; perl -e 'binmode STDOUT; print "Jos\xc3\xa9 \xf0\x9f\xa6\x80 no such byte\n";' > "$T/i5"; perl -e 'binmode STDOUT; print "x" x 70000, "\xff", "\xc3\xa9" x 9000;' > "$T/i6"
uname -s; tail=0
for v in old new; do [ $v = old ] && root="$1" || root="$2"
  for s in "unset, UTF-8" "unset, none" "exported C" "exported UTF-8"; do
    good=0; bad=0; why=
    for i in 1 2 3 4 5 6; do
      perl -0777 -pe 'BEGIN{binmode STDIN;binmode STDOUT} tr/\xff/\x00/' < "$T/i$i" > "$T/want"; rm -f "$T/got"
      e=(env -u LC_ALL -u LANG -u LC_CTYPE); case "$s" in "unset, UTF-8") e+=(LANG=en_US.UTF-8);; "exported C") e+=(LC_ALL=C);; "exported UTF-8") e+=(LC_ALL=en_US.UTF-8);; esac
      "${e[@]}" bash -c 'source "$1/hooks-handlers/mmry-client.sh" >/dev/null 2>&1; set +eu; set -o pipefail; IFS= read -r -d "" t < "$2"; mmry_foundation_restore_nul "$t" > "$3"; exit $?' _ "$root" "$T/i$i" "$T/got" 2> "$T/err"; c=$?
      if [ $c = 0 ] && cmp -s "$T/want" "$T/got"; then good=$((good+1)); else bad=$((bad+1)); why="$why text $i: exit $c $(head -1 "$T/err" | cut -c1-80);"; fi
    done
    echo "$v | LC_ALL $s | right $good wrong $bad |$why"; [ $v = new ] && tail=$((tail+bad))
  done
done
echo "NEW WRONG IN ALL: $tail"; [ $tail = 0 ]
