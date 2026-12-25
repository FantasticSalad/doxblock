#!/usr/bin/env bash
# Checks that every SKILL.md's front matter is YAML a strict parser accepts:
#
#   bash tests/frontmatter.test.sh
#
# Claude Code reads an unquoted value with ": " in it. Strict parsers refuse the whole file, and
# an installer that uses one (npx skills, for one) then says the repository has no skills.
# This covers the one-line "key: value" front matter used here, not all of YAML.
set -u
HERE=$(cd "$(dirname "$0")" && pwd)
n=0; fails=0
check() { n=$((n + 1)); if [ "$1" = 0 ]; then printf 'ok   %s\n' "$2"; else fails=$((fails + 1)); printf 'FAIL %s\n' "$2"; fi; }

# Prints each problem in the front matter on standard input, and exits 1 if there are any.
strict() {
  awk -v sq="'" '
    function bad(why) { printf "     | line %d: %s\n", NR, why; found = 1 }
    { sub(/\r$/, "") }
    NR == 1 { if ($0 != "---") { bad("no front matter"); exit } next }
    $0 == "---" { closed = 1; exit }
    !/^[A-Za-z][A-Za-z0-9_-]*: ./ { bad("not a one-line key and value"); next }
    {
      key = $0; sub(/:.*/, "", key); seen[key] = 1
      v = $0; sub(/^[^:]*: +/, "", v); sub(/ +$/, "", v)
      first = substr(v, 1, 1); last = substr(v, length(v), 1)
      if (first == sq) {
        if (length(v) < 2 || last != sq) { bad(key ": the quote is not closed"); next }
        v = substr(v, 2, length(v) - 2); gsub(sq sq, "", v)
        if (index(v, sq)) bad(key ": a single quote inside is not doubled")
      } else if (first == "\"") {
        if (length(v) < 2 || last != "\"") { bad(key ": the quote is not closed"); next }
        v = substr(v, 2, length(v) - 2); gsub(/\\./, "", v)
        if (index(v, "\"")) bad(key ": a double quote inside is not escaped")
      } else {
        if (v ~ /: / || v ~ /:$/) bad(key ": an unquoted value has a colon and a space in it")
        if (v ~ / #/) bad(key ": an unquoted value has a comment mark in it")
        if (index("[]{}&*!|>%@`,?#-", first)) bad(key ": an unquoted value starts with " first)
      }
    }
    END {
      if (!found && !closed) { print "     | the front matter is never closed"; found = 1 }
      if (!found && !(seen["name"] && seen["description"])) { print "     | no name or no description"; found = 1 }
      exit found
    }'
}
sample() { printf -- '---\nname: x\n%s\n---\n\nbody: with: colons\n' "$1" | strict >/dev/null; }

echo "# the check itself"
sample 'description: Plain words, with a dash - and "quotes" inside.'; check $? 'accepts a plain value'
sample "description: 'It''s quoted: colons are fine.'"; check $? 'accepts a quoted value with a colon'
sample 'description: "Quoted: with an \"escape\"."'; check $? 'accepts a double-quoted value with a colon'
! sample 'description: Use for "x": it does y.'; check $? 'refuses an unquoted colon and space'
! sample "description: 'It's not doubled.'"; check $? 'refuses a single quote that is not doubled'
! sample "description: 'Never closed."; check $? 'refuses a quote that is not closed'
! sample 'description: Ends in a #comment'; check $? 'refuses an unquoted comment mark'
! sample 'license: MIT'; check $? 'refuses a file with no description'

echo "# this repository"
found=0
for f in "$HERE"/../skills/*/SKILL.md; do
  [ -f "$f" ] || continue
  found=1
  strict < "$f"; check $? "skills/${f##*/skills/} is strict YAML"
done
[ "$found" = 1 ]; check $? 'there is a SKILL.md to check'

printf '\n%s of %s passed\n' "$((n - fails))" "$n"
[ "$fails" = 0 ]
