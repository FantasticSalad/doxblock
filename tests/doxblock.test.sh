#!/usr/bin/env bash
# Tests for doxblock.sh's checks, against throwaway repos with made-up names:
#
#   bash tests/doxblock.test.sh
#
# No network unless DOXBLOCK_NETWORK_TESTS=1: the private repo names come from
# DOXBLOCK_TEST_PRIVATE_NAMES, and the pre-push cases use local remotes.
set -u
HERE=$(cd "$(dirname "$0")" && pwd)
DX="$HERE/../skills/doxblock/scripts/doxblock.sh"
BOX=$(mktemp -d "${TMPDIR:-/tmp}/dx-test.XXXXXX") || exit 2
trap 'cd / && rm -rf "$BOX"' EXIT
R="$BOX/repo"
OK_EMAIL='12345+fixture@users.noreply.github.com'
printf '[user]\n\tname = Fixture\n\temail = %s\n[commit]\n\tgpgsign = false\n[tag]\n\tgpgsign = false\n[init]\n\tdefaultBranch = main\n' "$OK_EMAIL" > "$BOX/gitconfig"
export GIT_CONFIG_GLOBAL="$BOX/gitconfig" GIT_CONFIG_NOSYSTEM=1
export HOME="$BOX/fixture-user"            # the home folder the built-in path check looks for
export DOXBLOCK_HOME="$BOX/dxhome" LAST_DRINKS_HOME="$BOX/ldhome"
export DOXBLOCK_TEST_PRIVATE_NAMES=$'fixture-private-repo\nPlainword\nsnake_case_repo'
export DOXBLOCK_GH="$BOX/no-gh-here"
mkdir -p "$HOME" "$DOXBLOCK_HOME"
URL=https://github.com/fixture-owner/fixture-public.git
ZERO_SHA=0000000000000000000000000000000000000000
n=0; fails=0; out=""

pass() { n=$((n + 1)); printf 'ok   %s\n' "$1"; }
fail() { n=$((n + 1)); fails=$((fails + 1)); printf 'FAIL %s\n' "$1"; printf '%s\n' "$out" | sed 's/^/     | /'; }
config() { printf '%s\n' "$@" > "$DOXBLOCK_HOME/config.md"; }
commit() {  # <email> <message> ; commits whatever is staged
  GIT_AUTHOR_NAME=Fixture GIT_AUTHOR_EMAIL="$1" GIT_COMMITTER_NAME=Fixture GIT_COMMITTER_EMAIL="$1" \
    git -C "$R" commit -q --allow-empty -m "$2"
}
add() { printf '%s\n' "$2" >> "$R/$1"; git -C "$R" add "$1"; }
scan() { out=$(bash "$DX" scan "$R" "$@" 2>&1); }
accepts() { if scan "$2"; then pass "$1"; else fail "$1"; fi; }
refuses() {  # <description> <range> <text the report must contain>
  local rc
  scan "$2"; rc=$?
  if [ "$rc" = 0 ]; then fail "$1"
  elif [ "$rc" != 1 ]; then fail "$1 (exit $rc, not 1)"
  elif grep -q -- "$3" <<<"$out"; then pass "$1"
  else fail "$1 (wrong reason)"; fi
}
lacks() {  # <description> <text the last output must not contain>
  if grep -q -i -- "$2" <<<"$out"; then fail "$1"; else pass "$1"; fi
}
has() {  # <description> <text the last output must contain>
  if grep -q -- "$2" <<<"$out"; then pass "$1"; else fail "$1"; fi
}
# One commit on top of the clean base, checked alone.
case_commit() {  # accepts|refuses <description> <email> <message> <file> <line> [<expected text>]
  git -C "$R" checkout -q -B case base
  [ -z "$5" ] || add "$5" "$6"
  commit "$3" "$4"
  if [ "$1" = accepts ]; then accepts "$2" base..case; else refuses "$2" base..case "$7"; fi
}

git init -q -b main "$R"
git -C "$R" config core.autocrlf false
git -C "$R" remote add origin "$URL"
add README.md 'A public fixture. Clone github.com/fixture-owner/fixture-public.'
commit "$OK_EMAIL" 'Initial commit'
git -C "$R" branch base
: > "$DOXBLOCK_HOME/config.md"

echo "# identities"
case_commit accepts 'a clean commit passes' "$OK_EMAIL" 'Add a detection' notes.txt 'ordinary text about workspaces and plainword'
case_commit refuses 'a personal email is refused by default' someone@example.com 'Add a thing' '' '' 'not one of your public identities'
lacks '...without printing the email' 'someone@example.com'
scan base..case --show
has '...and --show prints it' 'someone@example.com'
case_commit refuses 'an AI author is refused' noreply@anthropic.com 'Add a thing' '' '' 'author: the email'
config '## Public identities' '- release@example.invalid' '- `*@corp.example.org`'
case_commit accepts 'a listed identity passes' release@example.invalid 'Release' '' ''
case_commit accepts 'a listed *@domain passes' dev@corp.example.org 'Release' '' ''
case_commit refuses 'with a list, the noreply default no longer applies' "$OK_EMAIL" 'Release' '' '' 'not one of your public identities'
case_commit refuses 'a lookalike domain fails the *@domain rule' dev@evilcorp.example.org 'Release' '' '' 'not one of your public identities'
: > "$DOXBLOCK_HOME/config.md"

echo "# personal and private terms"
config '## Personal terms' '- Jane Fixturedoe' '- `jfixture@example.net`'
case_commit refuses 'a personal term in a file is refused' "$OK_EMAIL" 'Add licence' LICENSE 'Copyright (c) 2026 Jane Fixturedoe' 'LICENSE:1: personal term'
lacks '...without printing it' 'fixturedoe'
case_commit refuses 'a personal term matches in any case' "$OK_EMAIL" 'Add note' notes.txt 'mail JFIXTURE@EXAMPLE.NET' 'personal term'
git -C "$R" checkout -q -B case base
GIT_AUTHOR_NAME='Jane Fixturedoe' GIT_AUTHOR_EMAIL="$OK_EMAIL" GIT_COMMITTER_NAME=Fixture GIT_COMMITTER_EMAIL="$OK_EMAIL" git -C "$R" commit -q --allow-empty -m 'Add'
refuses 'a personal term in the author name is refused, as "author name"' base..case 'author name: personal term'
: > "$DOXBLOCK_HOME/config.md"
case_commit refuses 'a hyphenated private repo name is refused anywhere' "$OK_EMAIL" 'Add note' notes.txt 'read the fixture-private-repo checkout' 'private repo name'
case_commit refuses 'an underscored private repo name is refused anywhere' "$OK_EMAIL" 'Add note' notes.txt 'see snake_case_repo' 'private repo name'
case_commit refuses 'a plain private repo name is refused as owner/name' "$OK_EMAIL" 'Add note' notes.txt 'https://github.com/fixture-owner/Plainword/blob/main/x.md' 'private repo name'
case_commit accepts 'a plain private repo name in prose passes' "$OK_EMAIL" 'Add note' notes.txt 'a plainword sentence' ''
case_commit refuses 'a private repo name in a message is refused' "$OK_EMAIL" 'Port from fixture-private-repo' '' '' 'message line 1: private repo name'
DOXBLOCK_TEST_PRIVATE_NAMES=$'fixture-public\nfixture-private-repo' case_commit accepts "the public repo's own name passes" "$OK_EMAIL" 'Add note' notes.txt 'this is fixture-public' ''
printf '# my terms\n\nacme-widgets-tenant\r\n' > "$DOXBLOCK_HOME/private-terms.txt"
case_commit refuses 'a term from the private terms file is refused' "$OK_EMAIL" 'Add note' notes.txt 'for acme-widgets-tenant' 'private term'
lacks '...without printing it' 'acme-widgets'
config '## Settings' '- private terms: ~/elsewhere/terms.txt'
mkdir -p "$HOME/elsewhere"; printf 'globex\n' > "$HOME/elsewhere/terms.txt"
case_commit refuses 'the private terms setting moves the file' "$OK_EMAIL" 'Add note' notes.txt 'for globex' 'private term'
config '## Settings' '- private terms: ~/missing.txt'
git -C "$R" checkout -q -B case base; commit "$OK_EMAIL" 'x'
scan base..case
if [ $? = 2 ]; then pass 'a private terms file named but missing is exit 2'; else fail 'a private terms file named but missing is exit 2'; fi
rm -f "$DOXBLOCK_HOME/private-terms.txt"; : > "$DOXBLOCK_HOME/config.md"

echo "# the private-name list"
git -C "$R" checkout -q -B case base; add notes.txt 'read the fixture-private-repo checkout'; commit "$OK_EMAIL" 'Note'
out=$(env -u DOXBLOCK_TEST_PRIVATE_NAMES bash "$DX" scan "$R" base..case 2>&1)
if [ $? = 2 ] && grep -q "gh auth login" <<<"$out"; then pass 'no gh and no saved list: exit 2, saying how to fix it'; else fail 'no gh and no saved list: exit 2, saying how to fix it'; fi
printf 'fixture-private-repo\n' > "$DOXBLOCK_HOME/private-repos.txt"
out=$(env -u DOXBLOCK_TEST_PRIVATE_NAMES bash "$DX" scan "$R" base..case 2>&1)
if [ $? = 1 ] && grep -q "saved" <<<"$out"; then pass 'no gh but a saved list: the saved list is used, and said'; else fail 'no gh but a saved list: the saved list is used, and said'; fi
rm -f "$DOXBLOCK_HOME/private-repos.txt"
config '## Settings' '- private names: off'
out=$(env -u DOXBLOCK_TEST_PRIVATE_NAMES bash "$DX" scan "$R" base..case 2>&1)
if [ $? = 0 ]; then pass 'private names: off needs no gh'; else fail 'private names: off needs no gh'; fi
: > "$DOXBLOCK_HOME/config.md"

echo "# paths"
case_commit refuses 'the home folder, Windows form, is refused' "$OK_EMAIL" 'Add note' notes.txt 'C:\Users\fixture-user\notes' 'home folder path'
case_commit refuses 'the home folder, JSON-escaped, is refused' "$OK_EMAIL" 'Add note' notes.json '{"p": "C:\\Users\\fixture-user\\x"}' 'home folder path'
case_commit refuses 'the home folder, Git Bash form, is refused' "$OK_EMAIL" 'Add note' notes.txt 'cd /c/Users/fixture-user/x' 'home folder path'
case_commit refuses 'the home folder, macOS form, is refused' "$OK_EMAIL" 'Add note' notes.txt 'open /Users/fixture-user/Desktop' 'home folder path'
case_commit refuses 'the home folder, Linux form, is refused' "$OK_EMAIL" 'Add note' notes.txt 'see /home/fixture-user/.config' 'home folder path'
case_commit accepts 'a longer name passes' "$OK_EMAIL" 'Add note' notes.txt 'see /home/fixture-users/x and /home/fixture-user2' ''
git -C "$R" checkout -q -B case base; add notes.txt "C:/Users/O'Brien Smith/Documents"; commit "$OK_EMAIL" 'Note'
mkdir -p "$BOX/O'Brien Smith"
out=$(HOME="$BOX/O'Brien Smith" bash "$DX" scan "$R" base..case 2>&1)
if [ $? = 1 ] && grep -q 'home folder path' <<<"$out"; then pass 'a home folder with a space and an apostrophe is matched'; else fail 'a home folder with a space and an apostrophe is matched'; fi
config '## Paths' '- D:/Clients' '- ~/work' '- /srv/private'
case_commit refuses 'a paths entry, Windows form, is refused' "$OK_EMAIL" 'Add note' notes.txt 'saved in D:\Clients\acme' 'machine path'
case_commit refuses 'a paths entry, Git Bash form, is refused' "$OK_EMAIL" 'Add note' notes.txt 'cd /d/clients/acme' 'machine path'
case_commit refuses 'a paths entry, WSL form, is refused' "$OK_EMAIL" 'Add note' notes.txt 'cd /mnt/d/Clients' 'machine path'
case_commit refuses 'a ~ entry, as written, is refused' "$OK_EMAIL" 'Add note' notes.txt 'cd ~/work/thing' 'machine path'
case_commit refuses 'a Unix entry is refused' "$OK_EMAIL" 'Add note' notes.txt 'mount /srv/private here' 'machine path'
case_commit accepts 'a paths entry inside a longer path passes' "$OK_EMAIL" 'Add note' notes.txt 'see src/d/clients and /srv/private-ish' ''
: > "$DOXBLOCK_HOME/config.md"

echo "# patterns"
config '## Patterns' '- ticket ids: `TICKET-[0-9]+`' '## Message patterns' '- `^wip( |$)`'
case_commit refuses 'a pattern in a file is refused, with its label' "$OK_EMAIL" 'Add note' notes.txt 'fixes TICKET-1234' 'ticket ids'
case_commit refuses 'a message pattern in a message is refused' "$OK_EMAIL" 'WIP stuff' '' '' 'your pattern'
case_commit accepts 'a message pattern in a file passes' "$OK_EMAIL" 'Add note' notes.txt 'wip' ''
config '## Patterns' '- broken: `([a-z]`'
git -C "$R" checkout -q -B case base; commit "$OK_EMAIL" 'x'
scan base..case
if [ $? = 2 ] && grep -q 'valid extended regular expression' <<<"$out"; then pass 'an invalid pattern is exit 2, named'; else fail 'an invalid pattern is exit 2, named'; fi
config '## Patterns' '- everything: `x*`'
scan base..case
if [ $? = 2 ] && grep -q 'empty line' <<<"$out"; then pass 'a pattern that matches every line is exit 2'; else fail 'a pattern that matches every line is exit 2'; fi
: > "$DOXBLOCK_HOME/config.md"

echo "# attribution"
case_commit refuses 'an AI co-author trailer is refused' "$OK_EMAIL" $'Add a thing\n\nCo-Authored-By: Claude <noreply@anthropic.com>' '' '' 'message line 3: AI attribution'
case_commit refuses 'a "Generated with" line is refused' "$OK_EMAIL" $'Add a thing\n\nGenerated with [Claude Code](https://example.com)' '' '' 'AI attribution'
case_commit refuses "Copilot's co-author address is refused" "$OK_EMAIL" $'Add a thing\n\nCo-authored-by: Helper <198982749+Copilot@users.noreply.github.com>' '' '' 'AI attribution'
case_commit accepts 'a human co-author passes' "$OK_EMAIL" $'Add a thing\n\nCo-Authored-By: Sam Person <sam@example.com>' '' ''
case_commit accepts 'attribution text in a file passes (messages only)' "$OK_EMAIL" 'Add docs' docs.md 'Co-Authored-By: Claude <noreply@anthropic.com>' ''
config '## Settings' '- attribution: off'
case_commit accepts 'attribution: off lets a trailer through' "$OK_EMAIL" $'Add a thing\n\nCo-Authored-By: Claude <noreply@anthropic.com>' '' ''
: > "$DOXBLOCK_HOME/config.md"

echo "# session notes"
case_commit accepts 'a note line passes without last-drinks' "$OK_EMAIL" $'Add a thing\n\nState: done' '' ''
mkdir -p "$LAST_DRINKS_HOME"; : > "$LAST_DRINKS_HOME/config.md"
case_commit refuses 'with last-drinks set up, a note line is refused' "$OK_EMAIL" $'Add a thing\n\nState: done' '' '' 'session note line'
config '## Settings' '- last-drinks notes: off'
case_commit accepts '...unless the setting is off' "$OK_EMAIL" $'Add a thing\n\nNext: more' '' ''
rm -rf "$LAST_DRINKS_HOME"; : > "$DOXBLOCK_HOME/config.md"

echo "# reading the commits"
git -C "$R" checkout -q -B case base
printf 'one\ntwo\nthree\n' > "$R/three.txt"; git -C "$R" add three.txt; commit "$OK_EMAIL" 'Three lines'
git -C "$R" branch three
add three.txt 'see fixture-private-repo'; commit "$OK_EMAIL" 'Fourth'
refuses 'a finding names its file and line' three..case 'three.txt:4: private repo name'
add three.txt '++ fixture-private-repo, as if a header'; commit "$OK_EMAIL" 'Fifth'
refuses 'a line starting with ++ is scanned, not taken for a file header' three..case 'three.txt:5: private repo name'
case_commit refuses 'a private term in a file name is refused' "$OK_EMAIL" 'Add file' fixture-private-repo.md 'plain' 'a file name in this commit: private repo name'
lacks '...without printing the name' 'fixture-private-repo'
git -C "$R" checkout -q -B case base
printf '\000\001binary' > "$R/fixture-private-repo.bin"; git -C "$R" add fixture-private-repo.bin; commit "$OK_EMAIL" 'Add binary'
refuses "a binary file's name is checked" base..case 'a file name in this commit'
git -C "$R" checkout -q -B case base
add fixture-private-repo.txt 'and fixture-private-repo inside'; commit "$OK_EMAIL" 'Add both'
refuses "a flagged file's lines don't name it" base..case '(a flagged file name):1'
lacks '...anywhere' 'fixture-private-repo'
git -C "$R" checkout -q -B case base
mkdir -p "$R/ports"; add ports/fixture-private-repo.md 'notes'; commit "$OK_EMAIL" 'Add port notes'
git -C "$R" branch named
config '## Personal terms' '- Jane Fixturedoe'
add ports/fixture-private-repo.md 'by Jane Fixturedoe'; commit "$OK_EMAIL" 'More'
refuses "...nor does a file whose flagged name is already out" named..case '(a flagged file name):2: personal term'
lacks '...anywhere' 'fixture-private-repo'
: > "$DOXBLOCK_HOME/config.md"
git -C "$R" checkout -q -B case base
mkdir -p "$R/.git/info"; printf '* -diff\n' > "$R/.git/info/attributes"
add notebook.ipynb '{"source": "see fixture-private-repo"}'; commit "$OK_EMAIL" 'Add notebook'
refuses "a repo's attributes can't hide a file's text" base..case 'notebook.ipynb:1'
rm -f "$R/.git/info/attributes"
git -C "$R" checkout -q -B case base
add notes.txt 'see fixture-private-repo'; commit "$OK_EMAIL" 'Note'
real=$(git -C "$R" rev-parse HEAD)
git -C "$R" checkout -q -B decoy base; add notes.txt 'harmless'; commit "$OK_EMAIL" 'Note'
git -C "$R" replace "$real" "$(git -C "$R" rev-parse HEAD)"
git -C "$R" checkout -q case
refuses "a replace ref can't swap in a clean commit" base..case 'private repo name'
git -C "$R" replace -d "$real" >/dev/null
git -C "$R" checkout -q -f -B case base
git -C "$R" config log.diffMerges off
git -C "$R" checkout -q -B case base; git -C "$R" rm -q README.md; commit "$OK_EMAIL" 'Remove'
accepts "deleting a file is never refused for its name" base..case
git -C "$R" checkout -q -B side base; add side.txt 'side'; commit "$OK_EMAIL" 'Side work'
git -C "$R" checkout -q -B case base; add main.txt 'main'; commit "$OK_EMAIL" 'Main work'
git -C "$R" merge -q --no-ff --no-commit side >/dev/null 2>&1
add notes.txt 'slipped in: fixture-private-repo'
commit "$OK_EMAIL" 'Merge side'
refuses 'a line added in a merge commit is refused, even with log.diffMerges off' base..case 'notes.txt:1: private repo name'
git -C "$R" config --unset log.diffMerges
printf 'acmewidgets\n' > "$DOXBLOCK_HOME/private-terms.txt"
case_commit accepts 'a term inside an npm integrity hash passes' "$OK_EMAIL" 'Add lockfile' package-lock.json '      "integrity": "sha512-5mbUAcmeWidgetsRf9fT3ibzbSSEWiy63+osLmLw==",' ''
case_commit accepts 'a term inside a yarn integrity hash passes' "$OK_EMAIL" 'Add lockfile' yarn.lock '  integrity sha512-5mbUAcmeWidgetsRf9fT3ibzbSSEWiy63+osLmLw==' ''
case_commit refuses 'a term beside an integrity hash is refused' "$OK_EMAIL" 'Add lockfile' package-lock.json '      "integrity": "sha512-5mbUj3SiZXCuRf9f==", "note": "acmewidgets"' 'private term'
case_commit refuses 'a term in a hash on an ordinary line is refused' "$OK_EMAIL" 'Add note' notes.txt 'checksum sha512-5mbUAcmeWidgetsRf9fT3ibzbSSEWiy63+osLmLw==' 'private term'
rm -f "$DOXBLOCK_HOME/private-terms.txt"
git -C "$R" checkout -q -B case base
printf 'line one\r\nfixture-private-repo\r\n' > "$R/crlf.txt"; git -C "$R" add crlf.txt; commit "$OK_EMAIL" 'CRLF'
refuses 'a CRLF file is read' base..case 'crlf.txt:2'
# A temporary folder whose path holds backslashes (Windows' own form, or a name with \a in it on
# Unix): awk once read them as escapes, lost its pattern files and passed everything.
if [ "${OSTYPE:-}" = msys ] || [ "${OSTYPE:-}" = cygwin ]; then
  mkdir -p "$BOX/tmp dir"; slashed="$(cygpath -w "$BOX/tmp dir")"
else
  slashed="$BOX/back\\a\\_dir"; mkdir -p "$slashed"
fi
out=$(TMPDIR="$slashed" bash "$DX" scan "$R" base..case 2>&1); rc=$?
if [ "$rc" = 1 ] && grep -q 'crlf.txt:2: private repo name' <<<"$out"; then pass 'a temporary folder with backslashes in its path still refuses'; else fail 'a temporary folder with backslashes in its path still refuses'; fi

echo "# more home folder forms"
for form in '/var/home/fixture-user/x' 'C:\cygwin64\home\fixture-user\x' '/cygdrive/c/Users/fixture-user/x' \
            '\\wsl$\Ubuntu\home\fixture-user\x' '//wsl.localhost/Ubuntu/home/fixture-user/x' 'C:\Users\FIXTUR~1\AppData\Local\Temp'; do
  case_commit refuses "the home folder as $form" "$OK_EMAIL" 'Add note' notes.txt "see $form" 'home folder path'
done
mkdir -p "$BOX/srv/people/someone-x"
for form in "$(cd "$BOX/srv/people/someone-x" && pwd)" "$(cd "$BOX/srv/people/someone-x" && pwd -P)"; do
  git -C "$R" checkout -q -B case base; add notes.txt "kept in $form/cache"; commit "$OK_EMAIL" 'Note'
  out=$(HOME="$BOX/srv/people/someone-x" bash "$DX" scan "$R" base..case 2>&1)
  if [ $? = 1 ] && grep -q 'home folder path' <<<"$out"; then pass "the home folder by its full path, as $form"; else fail "the home folder by its full path, as $form"; fi
done
mkdir -p "$BOX/u/runner"
git -C "$R" checkout -q -B case base; add notes.txt 'cd /home/runner/work'; commit "$OK_EMAIL" 'Note'
out=$(HOME="$BOX/u/runner" bash "$DX" scan "$R" base..case 2>&1)
if [ $? = 0 ]; then pass 'a generic account name (runner) is not personal'; else fail 'a generic account name (runner) is not personal'; fi

echo "# settings mistakes"
settings_refused() {  # <description> <config lines...>: the scan refuses with a settings mistake
  local d=$1; shift
  printf '%s\n' "$@" > "$DOXBLOCK_HOME/config.md"
  git -C "$R" checkout -q -B case base; commit "$OK_EMAIL" 'x'
  scan base..case
  if [ $? = 2 ] && grep -q 'settings' <<<"$out"; then pass "$d"; else fail "$d"; fi
}
settings_refused 'an unknown heading refuses the push' '## Personal Termz' '- Jane'
settings_refused 'an item without a bullet refuses the push' '## Personal terms' 'Jane Fixturedoe'
settings_refused 'an unknown setting refuses the push' '## Settings' '- privat names: off'
settings_refused 'a path that is not absolute refuses the push' '## Paths' '- clients/acme'
settings_refused 'a pattern without backticks refuses the push' '## Patterns' '- ticket: ACME-[0-9]+'
printf '\357\273\277## Personal terms\n- Jane Fixturedoe\n' > "$DOXBLOCK_HOME/config.md"
case_commit refuses 'a settings file with a byte-order mark is read from its first line' "$OK_EMAIL" 'Add' notes.txt 'Jane Fixturedoe' 'personal term'
printf '## Personal Terms:\n- Jane Fixturedoe\n' > "$DOXBLOCK_HOME/config.md"
case_commit refuses 'a heading with a colon is read' "$OK_EMAIL" 'Add' notes.txt 'Jane Fixturedoe' 'personal term'
printf '```markdown\n## Personal terms\n- Jane Fixturedoe\n```\n' > "$DOXBLOCK_HOME/config.md"
case_commit refuses 'settings pasted inside a code fence are read' "$OK_EMAIL" 'Add' notes.txt 'Jane Fixturedoe' 'personal term'
printf '## Paths\n- $HOME/private\n- D:\n' > "$DOXBLOCK_HOME/config.md"
case_commit refuses 'a $HOME path entry is read' "$OK_EMAIL" 'Add' notes.txt "$(cd "$HOME" && pwd)/private/x" 'machine path'
case_commit refuses 'a bare drive entry is read' "$OK_EMAIL" 'Add' notes.txt 'saved to D:\backup' 'machine path'
: > "$DOXBLOCK_HOME/config.md"
printf '\357\273\277globex-first\n#acme-hashtag\n# a comment\n' > "$DOXBLOCK_HOME/private-terms.txt"
case_commit refuses 'a private terms file with a byte-order mark keeps its first term' "$OK_EMAIL" 'Add' notes.txt 'globex-first' 'private term'
case_commit refuses 'a term starting with # is a term, not a comment' "$OK_EMAIL" 'Add' notes.txt 'tag #acme-hashtag' 'private term'
printf 'g\000l\000o\000b\000e\000x\000\n\000' > "$DOXBLOCK_HOME/private-terms.txt"
git -C "$R" checkout -q -B case base; commit "$OK_EMAIL" 'x'
scan base..case
if [ $? = 2 ] && grep -q 'UTF-16' <<<"$out"; then pass 'a UTF-16 private terms file refuses the push'; else fail 'a UTF-16 private terms file refuses the push'; fi
rm -f "$DOXBLOCK_HOME/private-terms.txt"
printf '## Settings\n- private terms: ~/clients/acme-terms.txt\n' > "$DOXBLOCK_HOME/config.md"
scan base..case
if [ $? = 2 ] && ! grep -q 'acme' <<<"$out"; then pass "a missing private terms file doesn't print its path"; else fail "a missing private terms file doesn't print its path"; fi
: > "$DOXBLOCK_HOME/config.md"

echo "# matching"
case_commit refuses "Copilot's commit address is refused as an author" '198982749+Copilot@users.noreply.github.com' 'Add' '' '' 'belongs to an AI tool'
case_commit accepts 'a human co-author whose name contains an AI word passes' "$OK_EMAIL" $'Add\n\nCo-authored-by: Sam Cursorini <sam@example.com>' '' ''
mkdir -p "$R/.github/workflows"
DOXBLOCK_TEST_PRIVATE_NAMES=$'.github\nfixture-private-repo' case_commit accepts 'a private repo named .github only counts as owner/.github' "$OK_EMAIL" 'Add CI' .github/workflows/ci.yml 'on: push' ''
config '## Allowed names' '- fixture-private-repo'
case_commit accepts 'an allowed name passes' "$OK_EMAIL" 'Add note' notes.txt 'see fixture-private-repo' ''
: > "$DOXBLOCK_HOME/config.md"
# The gh login's own plain-named private repos count as login/name in a push to someone else's repo.
FAKEGH="$BOX/fake-gh.sh"
printf '%s\n' '#!/usr/bin/env bash' 'case "$1 $2" in' '  "api user") echo jane-fixture ;;' \
  '  "repo list") [ "$3" = jane-fixture ] && echo secretproj; exit 0 ;;' '  *) exit 1 ;;' 'esac' > "$FAKEGH"
chmod +x "$FAKEGH"
git -C "$R" checkout -q -B case base; add notes.txt 'https://github.com/jane-fixture/secretproj'; commit "$OK_EMAIL" 'Note'
out=$(env -u DOXBLOCK_TEST_PRIVATE_NAMES DOXBLOCK_GH="$FAKEGH" bash "$DX" scan "$R" base..case 2>&1)
if [ $? = 1 ] && grep -q 'private repo name' <<<"$out"; then pass "the gh login's plain-named private repo counts in someone else's repo"; else fail "the gh login's plain-named private repo counts in someone else's repo"; fi
rm -f "$DOXBLOCK_HOME/private-repos.txt" "$DOXBLOCK_HOME/github-login.txt"

echo "# pre-push"
REMOTE="$BOX/remote.git"
git init -q --bare "$REMOTE"
git -C "$R" push -q "$REMOTE" base:refs/heads/main 2>/dev/null
prepush() {  # <ref lines> [env...]: runs the hook as git would, in the repo
  out=$(cd "$R" && printf '%s\n' "$1" | env "${@:2}" bash "$DX" pre-push origin "$REMOTE" 2>&1)
}
git -C "$R" checkout -q -B case base; add notes.txt 'fine'; commit "$OK_EMAIL" 'Fine'
good=$(git -C "$R" rev-parse case); base=$(git -C "$R" rev-parse base)
prepush "refs/heads/main $good refs/heads/main $base" DOXBLOCK_FORCE_PUBLIC=1
if [ $? = 0 ]; then pass 'pre-push lets a clean update through'; else fail 'pre-push lets a clean update through'; fi
add notes.txt 'read the fixture-private-repo checkout'; commit "$OK_EMAIL" 'Note'
bad=$(git -C "$R" rev-parse case)
prepush "refs/heads/main $bad refs/heads/main $base" DOXBLOCK_FORCE_PUBLIC=1
if [ $? = 1 ] && grep -q REFUSED <<<"$out"; then pass 'pre-push refuses a bad update'; else fail 'pre-push refuses a bad update'; fi
prepush "refs/heads/main $bad refs/heads/main $base" X=1
if [ $? = 0 ]; then pass 'pre-push ignores a remote that is not GitHub'; else fail 'pre-push ignores a remote that is not GitHub'; fi
prepush "refs/heads/gone 0000000000000000000000000000000000000000 refs/heads/gone $base" DOXBLOCK_FORCE_PUBLIC=1
if [ $? = 0 ]; then pass 'pre-push lets a branch deletion through'; else fail 'pre-push lets a branch deletion through'; fi
prepush "refs/heads/new $good refs/heads/new 0000000000000000000000000000000000000000" DOXBLOCK_FORCE_PUBLIC=1
if [ $? = 0 ] && grep -q '^doxblock: 1 new commit' <<<"$out"; then pass 'a new branch checks only what the remote lacks'; else fail 'a new branch checks only what the remote lacks'; fi
prepush "refs/heads/work/fixture-private-repo $good refs/heads/work/fixture-private-repo 0000000000000000000000000000000000000000" DOXBLOCK_FORCE_PUBLIC=1
if [ $? = 1 ] && grep -q 'the new branch name in this push: private repo name' <<<"$out" && ! grep -q 'fixture-private' <<<"$out"; then pass "a new branch's name is checked, and not printed"; else fail "a new branch's name is checked, and not printed"; fi
prepush "refs/tags/release/fixture-private-repo $base refs/tags/release/fixture-private-repo 0000000000000000000000000000000000000000" DOXBLOCK_FORCE_PUBLIC=1
if [ $? = 1 ] && grep -q 'the new tag name in this push' <<<"$out"; then pass "a new tag's name is checked, even on a public commit"; else fail "a new tag's name is checked, even on a public commit"; fi
blob=$(printf 'Jane Fixturedoe\n' | git -C "$R" hash-object -w --stdin)
prepush "refs/tags/blobtag $blob refs/tags/blobtag 0000000000000000000000000000000000000000" DOXBLOCK_FORCE_PUBLIC=1
if [ $? = 2 ] && grep -q 'a file or a folder' <<<"$out"; then pass 'a tag on a blob is refused, not passed unread'; else fail 'a tag on a blob is refused, not passed unread'; fi
# Commits already public: on the remote's other branches, or on a public upstream's.
other_email=alice@example.com
git -C "$R" checkout -q -B pubmain base
add other.txt 'from a contributor'; commit "$other_email" 'Contribution'
git -C "$R" push -q "$REMOTE" pubmain:refs/heads/main 2>/dev/null
git -C "$R" checkout -q -B feature base; add mine.txt 'mine'; commit "$OK_EMAIL" 'Mine'
git -C "$R" push -q "$REMOTE" feature:refs/heads/feature 2>/dev/null
old=$(git -C "$R" rev-parse feature)
git -C "$R" merge -q --no-edit pubmain >/dev/null 2>&1
prepush "refs/heads/feature $(git -C "$R" rev-parse feature) refs/heads/feature $old" DOXBLOCK_FORCE_PUBLIC=1
if [ $? = 0 ]; then pass "merging the public main into a branch doesn't re-check main's commits"; else fail "merging the public main into a branch doesn't re-check main's commits"; fi
UP="$BOX/upstream.git"; FORK="$BOX/fork.git"
git init -q --bare "$UP"; git init -q --bare "$FORK"
git -C "$R" push -q "$FORK" base:refs/heads/main 2>/dev/null
git -C "$R" push -q "$UP" pubmain:refs/heads/main 2>/dev/null
git -C "$R" remote add upstream "$UP"; git -C "$R" remote add fork "$FORK"
git -C "$R" fetch -q upstream
git -C "$R" checkout -q -B topic upstream/main; add t.txt 'topic'; commit "$OK_EMAIL" 'Topic'
out=$(cd "$R" && printf 'refs/heads/topic %s refs/heads/topic %s\n' "$(git rev-parse topic)" "$ZERO_SHA" | DOXBLOCK_FORCE_PUBLIC=1 bash "$DX" pre-push fork "$FORK" 2>&1); rc=$?
if [ "$rc" = 0 ] && grep -q '1 new commit' <<<"$out"; then pass "a fork's new branch skips commits the public upstream has"; else fail "a fork's new branch skips commits the public upstream has"; fi
git -C "$R" remote remove upstream; git -C "$R" remote remove fork
# A remote with more refs than a command line holds.
MANY="$BOX/many.git"; git init -q --bare "$MANY"
git -C "$R" push -q "$MANY" base:refs/heads/main 2>/dev/null
for i in $(seq 1 1200); do printf 'create refs/heads/b%s %s\n' "$i" "$base"; done | git --git-dir="$MANY" update-ref --stdin
git -C "$R" checkout -q -B many base; add notes.txt 'see fixture-private-repo'; commit "$OK_EMAIL" 'Note'
out=$(cd "$R" && printf 'refs/heads/many %s refs/heads/many %s\n' "$(git rev-parse many)" "$ZERO_SHA" | DOXBLOCK_FORCE_PUBLIC=1 bash "$DX" pre-push origin "$MANY" 2>&1); rc=$?
if [ "$rc" = 1 ] && grep -q 'private repo name' <<<"$out"; then pass 'a remote with 1,200 branches is still checked'; else fail 'a remote with 1,200 branches is still checked'; fi
git -C "$R" checkout -q -B case base
GIT_COMMITTER_NAME=Fixture GIT_COMMITTER_EMAIL=private@example.com git -C "$R" tag -a v1 -m 'Release v1'
tag=$(git -C "$R" rev-parse v1)
prepush "refs/tags/v1 $tag refs/tags/v1 0000000000000000000000000000000000000000" DOXBLOCK_FORCE_PUBLIC=1
if [ $? = 1 ] && grep -q 'tagger: the email' <<<"$out"; then pass "an annotated tag's tagger email is checked"; else fail "an annotated tag's tagger email is checked"; fi
git -C "$R" tag -d v1 >/dev/null
GIT_COMMITTER_NAME=Fixture GIT_COMMITTER_EMAIL="$OK_EMAIL" git -C "$R" tag -a v1 -m $'Release v1\n\nbuilt from fixture-private-repo'
tag=$(git -C "$R" rev-parse v1)
prepush "refs/tags/v1 $tag refs/tags/v1 0000000000000000000000000000000000000000" DOXBLOCK_FORCE_PUBLIC=1
if [ $? = 1 ] && grep -q 'tag message line 3: private repo name' <<<"$out"; then pass "an annotated tag's message is checked"; else fail "an annotated tag's message is checked"; fi
git -C "$R" tag -d v1 >/dev/null

echo "# is it public?"
# shellcheck source=../skills/doxblock/scripts/doxblock.sh
. "$DX"
trap 'cd / && rm -rf "$BOX"' EXIT          # sourcing replaced it
set +o pipefail
for u in https://github.com/acme/widgets https://github.com/acme/widgets.git git@github.com:acme/widgets.git \
         ssh://git@ssh.github.com:443/acme/widgets.git https://github.com/acme/widgets/ https://GitHub.com/acme/widgets \
         https://GITHUB.COM/acme/widgets.GIT ssh://git@github.com:22/acme/widgets.git git+ssh://git@github.com/acme/widgets; do
  if [ "$(slug_of "$u")" = acme/widgets ]; then pass "slug of $u"; else out=$(slug_of "$u"); fail "slug of $u"; fi
done
[ -z "$(slug_of /srv/git/widgets.git)" ] && pass 'a local path is not GitHub' || fail 'a local path is not GitHub'
[ -z "$(slug_of 'C:/repos/widgets.git')" ] && pass 'a Windows path is not GitHub' || fail 'a Windows path is not GitHub'
[ "$(remote_of https://gitlab.com/acme/widgets.git)" = other ] && pass 'another host is not GitHub' || fail 'another host is not GitHub'
[ "$(remote_of https://gist.github.com/abc123def.git)" = 'gist abc123def' ] && pass 'a gist is recognised' || fail 'a gist is recognised'
[ "$(remote_of git@gist.github.com:abc123def.git)" = 'gist abc123def' ] && pass 'a gist over SSH is recognised' || fail 'a gist over SSH is recognised'
out=$(bash "$DX" is-public https://gist.github.com/someone/abc123def 2>&1); [ $? = 0 ] && pass 'a gist always counts as public' || fail 'a gist always counts as public'
if command -v ssh >/dev/null 2>&1 && ssh -G github.com >/dev/null 2>&1; then
  ssh() { if [ "$1" = -G ] && [ "$2" = github-personal ]; then printf 'user git\nhostname github.com\n'; elif [ "$1" = -G ] && [ "$2" = work-git ]; then printf 'hostname git.example.org\n'; else command ssh "$@"; fi; }
  [ "$(remote_of git@github-personal:acme/widgets.git)" = 'github acme/widgets' ] && pass 'an SSH alias for github.com is followed' || fail 'an SSH alias for github.com is followed'
  [ "$(remote_of git@work-git:acme/widgets.git)" = other ] && pass 'an SSH alias for another host is not GitHub' || fail 'an SSH alias for another host is not GitHub'
  ssh() { [ "$1" = -G ] && return 255; command ssh "$@"; }
  case "$(remote_of git@nowhere-alias:acme/widgets.git)" in unknown*) pass "an SSH host that doesn't resolve can't be placed" ;; *) fail "an SSH host that doesn't resolve can't be placed" ;; esac
  unset -f ssh
else
  echo "skip the SSH alias checks (no ssh -G here)"
fi
c() { classify_anonymous "$1" "$2"; }
[ "$(c 0 '')" = public ] && pass 'an anonymous read that works means public' || fail 'an anonymous read that works means public'
[ "$(c 128 $'remote: Repository not found.\nfatal: repository not found')" = private ] && pass '"not found" means private' || fail '"not found" means private'
[ "$(c 128 "fatal: could not read Username for 'https://github.com': terminal prompts disabled")" = private ] && pass 'a credentials prompt means private' || fail 'a credentials prompt means private'
[ "$(c 128 'fatal: unable to access: Could not resolve host: github.com')" = unknown ] && pass 'no network is unknown' || fail 'no network is unknown'
[ "$(c 128 'fatal: unable to access: The requested URL returned error: 403')" = unknown ] && pass 'a 403 is unknown, never private' || fail 'a 403 is unknown, never private'
out=$(DOXBLOCK_TEST_OFFLINE=1 bash "$DX" is-public "$URL" 2>&1); rc=$?
[ "$rc" = 2 ] && pass "can't ask GitHub and not listed: can't tell (exit 2)" || fail "can't ask GitHub and not listed: can't tell (exit 2)"
config '## Public repos' '- fixture-owner/fixture-public'
out=$(DOXBLOCK_TEST_OFFLINE=1 bash "$DX" is-public "$URL" 2>&1); rc=$?
[ "$rc" = 0 ] && pass 'listed under public repos: public' || fail 'listed under public repos: public'
: > "$DOXBLOCK_HOME/config.md"
out=$(cd "$R" && printf 'refs/heads/main %s refs/heads/main %s\n' "$bad" "$base" | DOXBLOCK_TEST_OFFLINE=1 bash "$DX" pre-push origin "$URL" 2>&1); rc=$?
if [ "$rc" = 2 ] && grep -q "couldn't tell" <<<"$out"; then pass "a push it can't place is refused"; else fail "a push it can't place is refused"; fi
if [ "${DOXBLOCK_NETWORK_TESTS:-}" = 1 ]; then
  out=$(bash "$DX" is-public https://github.com/octocat/Hello-World 2>&1); rc=$?
  [ "$rc" = 0 ] && grep -q anonymous <<<"$out" && pass 'network: a public repo reads as public, anonymously' || fail 'network: a public repo reads as public, anonymously'
  out=$(bash "$DX" is-public https://github.com/octocat/doxblock-no-such-repo-fixture 2>&1); rc=$?
  [ "$rc" = 1 ] && grep -q anonymous <<<"$out" && pass 'network: a missing repo reads as not public' || fail 'network: a missing repo reads as not public'
else
  echo "skip the two network checks (DOXBLOCK_NETWORK_TESTS=1 runs them)"
fi

printf '\n%s of %s passed\n' "$((n - fails))" "$n"
[ "$fails" = 0 ]
