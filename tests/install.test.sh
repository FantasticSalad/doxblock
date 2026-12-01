#!/usr/bin/env bash
# Tests for install, doctor and uninstall, and for real pushes through the hook git runs from its
# config (git 2.54 or later):
#
#   bash tests/install.test.sh
#
# Everything happens in a temporary folder with its own git config file and a home folder whose
# name has a space and an apostrophe, the way many profile folders do. The "public" remote is a
# local bare repo; DOXBLOCK_FORCE_PUBLIC makes the hook treat it as public.
set -u
HERE=$(cd "$(dirname "$0")" && pwd)
DX="$HERE/../skills/doxblock/scripts/doxblock.sh"
# shellcheck source=../skills/doxblock/scripts/config.sh
. "$HERE/../skills/doxblock/scripts/config.sh"
if ! git_at_least 2 54; then
  echo "SKIP: git $(git_version) is older than 2.54, which runs hooks from git's config"
  [ "${DOXBLOCK_REQUIRE_HOOK_TESTS:-}" = 1 ] && exit 1
  exit 0
fi
BOX=$(mktemp -d "${TMPDIR:-/tmp}/dx-install.XXXXXX") || exit 2
BOX=$(canon "$BOX")
trap 'cd / && rm -rf "$BOX"' EXIT
OK_EMAIL='12345+fixture@users.noreply.github.com'
export HOME="$BOX/o'brien home"
export GIT_CONFIG_GLOBAL="$HOME/.gitconfig" GIT_CONFIG_NOSYSTEM=1
# The installed hook ignores DOXBLOCK_GH and DOXBLOCK_TEST_PRIVATE_NAMES, so the settings turn the
# private-name check off (it would ask GitHub) and a personal term makes the findings.
export DOXBLOCK_HOME="$HOME/.doxblock" DOXBLOCK_GH="$BOX/no-gh-here" DOXBLOCK_FORCE_PUBLIC=1
mkdir -p "$HOME/.doxblock"
printf '## Settings\n- private names: off\n\n## Personal terms\n- Jane Fixturedoe\n' > "$DOXBLOCK_HOME/config.md"
. "$HERE/../skills/doxblock/scripts/config.sh"   # again, so it reads this test's home
printf '[user]\n\tname = Fixture\n\temail = %s\n[commit]\n\tgpgsign = false\n[init]\n\tdefaultBranch = main\n' "$OK_EMAIL" > "$GIT_CONFIG_GLOBAL"
n=0; fails=0; out=""
pass() { n=$((n + 1)); printf 'ok   %s\n' "$1"; }
fail() { n=$((n + 1)); fails=$((fails + 1)); printf 'FAIL %s\n' "$1"; printf '%s\n' "$out" | sed 's/^/     | /'; }
check() { if [ "$1" = 0 ]; then pass "$2"; else fail "$2"; fi; }

R="$BOX/repo"; REMOTE="$BOX/remote.git"
git init -q --bare "$REMOTE"
git init -q -b main "$R"
git -C "$R" remote add origin "$REMOTE"
git -C "$R" commit -q --allow-empty -m init
step=0
push() {  # <description> pushed|refused [-c key=value | --no-verify]: a new commit, then a push
  local want=$2 got; shift 2
  local -a gopts popts
  gopts=(); popts=()
  case "${1:-}" in
    -c) gopts=(-c "$2") ;;
    --no-verify) popts=(--no-verify) ;;
  esac
  step=$((step + 1))
  git -C "$R" commit -q --allow-empty -m "step $step"
  if out=$(cd "$R" && git ${gopts[@]+"${gopts[@]}"} push ${popts[@]+"${popts[@]}"} origin main 2>&1); then got=pushed; else got=refused; fi
  [ "$got" = "$want" ]
}
bad_commit() { printf 'written by Jane Fixturedoe\n' >> "$R/notes.txt"; git -C "$R" add notes.txt; git -C "$R" commit -q -m "bad $step"; }
undo_bad() { git -C "$R" reset -q --hard "origin/main"; }

echo "# install"
out=$(bash "$DX" install 2>&1)
[ -z "$(git config --global --get hook.doxblock.command)" ] && [ ! -e "$DOXBLOCK_HOME/bin" ]
check $? 'install without --apply changes nothing'
grep -q 'install --apply' <<<"$out"; check $? '...and says how to apply it'
out=$(bash "$DX" install --apply 2>&1)
check $? 'install --apply succeeds'
cmd=$(git config --global --get hook.doxblock.command)
[ "$cmd" = "$(hook_command)" ] && case "$cmd" in "'"*"'\\''"*) true ;; *) false ;; esac
check $? 'the hook command is quoted, apostrophe and all'
[ "$(git config --global --get hook.doxblock.event)" = pre-push ]; check $? 'it runs on pre-push'
cmp -s "$DX" "$DOXBLOCK_HOME/bin/doxblock.sh" && [ -x "$DOXBLOCK_HOME/bin/doxblock.sh" ]
check $? 'the hook copy is in place and executable'
out=$(bash "$DX" install --apply 2>&1); check $? 'running it again is harmless'
[ "$(git config --global --get-all hook.doxblock.command | wc -l | tr -d ' ')" = 1 ]; check $? '...and leaves one command'

echo "# pushes"
push 'a clean push goes through' pushed; check $? 'a clean push goes through'
grep -q 'checked, nothing found' <<<"$out"; check $? '...and the hook ran'
bad_commit
push 'x' refused; check $? 'a push with a finding is refused'
grep -q 'personal term' <<<"$out"; check $? '...for the right reason'
out=$(cd "$R" && DOXBLOCK_HOME="$BOX/elsewhere" git push origin main 2>&1)
[ $? != 0 ] && grep -q 'personal term' <<<"$out"; check $? 'the hook reads the settings it was installed with, whatever DOXBLOCK_HOME says'
# A gh that always fails, first on PATH (in the form PATH takes: C:/... would split at the colon),
# so the real one, signed in or not, is never asked.
mkdir -p "$BOX/fakebin"; printf '#!/usr/bin/env bash\nexit 1\n' > "$BOX/fakebin/gh"; chmod +x "$BOX/fakebin/gh"
FAKEBIN="$BOX/fakebin"; [ "$DX_WIN" = 1 ] && FAKEBIN=$(cygpath -u "$FAKEBIN")
printf '## Personal terms\n- Jane Fixturedoe\n' > "$DOXBLOCK_HOME/config.md"
out=$(cd "$R" && PATH="$FAKEBIN:$PATH" DOXBLOCK_GH=true DOXBLOCK_TEST_PRIVATE_NAMES= git push origin main 2>&1)
[ $? != 0 ] && grep -q "couldn't list the private repo names" <<<"$out"; check $? 'the hook ignores DOXBLOCK_GH and DOXBLOCK_TEST_PRIVATE_NAMES'
printf '## Settings\n- private names: off\n\n## Personal terms\n- Jane Fixturedoe\n' > "$DOXBLOCK_HOME/config.md"
undo_bad

echo "# beside other hooks"
mkdir -p "$R/.husky"
printf '#!/usr/bin/env bash\necho "repo hook ran"\nexit 0\n' > "$R/.husky/pre-push"; chmod +x "$R/.husky/pre-push"
git -C "$R" config core.hooksPath .husky
push 'x' pushed; check $? 'with a repo-local hooks path (husky), a clean push goes through'
grep -q 'repo hook ran' <<<"$out" && grep -q 'checked, nothing found' <<<"$out"; check $? '...and both hooks ran'
bad_commit
push 'x' refused; check $? '...and a bad push is still refused'
undo_bad
git -C "$R" config --unset core.hooksPath
mkdir -p "$BOX/globalhooks"
printf '#!/usr/bin/env bash\necho "global hooks path ran"\nexit 0\n' > "$BOX/globalhooks/pre-push"; chmod +x "$BOX/globalhooks/pre-push"
git config --global core.hooksPath "$BOX/globalhooks"
bad_commit
push 'x' refused; check $? 'with a global hooks path, a bad push is still refused'
grep -q 'global hooks path ran' <<<"$out"; check $? '...and the other hook ran too'
undo_bad
git config --global --unset core.hooksPath

echo "# the switches SECURITY.md lists, each documented as getting past it"
bad_commit
push 'x' pushed --no-verify; check $? '--no-verify gets past it'
undo_bad; bad_commit
git -C "$R" config hook.doxblock.enabled false
push 'x' pushed; check $? "a repo's hook.doxblock.enabled=false gets past it"
git -C "$R" config --unset hook.doxblock.enabled; undo_bad; bad_commit
git -C "$R" config hook.pre-push.enabled false
push 'x' pushed; check $? "a repo's hook.pre-push.enabled=false gets past it"
git -C "$R" config --unset hook.pre-push.enabled; undo_bad; bad_commit
push 'x' pushed -c hook.doxblock.enabled=false; check $? 'git -c hook.doxblock.enabled=false gets past it'
undo_bad; bad_commit
out=$(cd "$R" && git commit -q --allow-empty -m env && GIT_CONFIG_COUNT=1 GIT_CONFIG_KEY_0=hook.doxblock.enabled GIT_CONFIG_VALUE_0=false git push origin main 2>&1)
check $? 'GIT_CONFIG_COUNT in the environment gets past it'
undo_bad; bad_commit
out=$(cd "$R" && git commit -q --allow-empty -m env2 && GIT_CONFIG_GLOBAL=/dev/null git push origin main 2>&1)
check $? 'GIT_CONFIG_GLOBAL pointed elsewhere gets past it'
undo_bad; bad_commit
git -C "$R" config hook.doxblock.command true
push 'x' pushed; check $? "a repo's own hook.doxblock.command gets past it"
git -C "$R" config --unset hook.doxblock.command; undo_bad; bad_commit
git -C "$R" config hook.doxblock.event ''
push 'x' pushed; check $? "a repo's empty hook.doxblock.event gets past it"
git -C "$R" config --unset-all hook.doxblock.event; undo_bad; bad_commit
out=$(cd "$R" && git send-pack "$REMOTE" main 2>&1); check $? 'git send-pack, which runs no hooks, gets past it'
git -C "$R" fetch -q origin; undo_bad
bad_commit
push 'x' refused; check $? 'with every switch put back, it refuses again'
undo_bad

echo "# doctor"
printf '## Personal terms\n- Jane Fixturedoe\n' > "$DOXBLOCK_HOME/config.md"
out=$(bash "$DX" doctor 2>&1); [ $? = 1 ] && grep -q "GitHub CLI isn't installed" <<<"$out"; check $? 'doctor says when private names is on and gh is missing'
printf '## Settings\n- private names: off\n## Personal Termz\n' > "$DOXBLOCK_HOME/config.md"
out=$(bash "$DX" doctor 2>&1); [ $? = 1 ] && grep -q 'not a section doxblock knows' <<<"$out"; check $? 'doctor lists settings mistakes'
printf '## Settings\n- private names: off\n' > "$DOXBLOCK_HOME/config.md"
out=$(bash "$DX" doctor 2>&1); check $? 'doctor is clean after install'
printf '# changed\n' >> "$DOXBLOCK_HOME/bin/doxblock.sh"
out=$(bash "$DX" doctor 2>&1); [ $? = 1 ] && grep -q 'differs' <<<"$out"; check $? 'doctor reports a stale hook copy'
out=$(bash "$DX" install 2>&1); grep -q 'replace the hook copy' <<<"$out"; check $? 'install says it would replace it'
out=$(bash "$DX" install --apply 2>&1); cmp -s "$DX" "$DOXBLOCK_HOME/bin/doxblock.sh"; check $? '...and install --apply does'
git -C "$R" config hook.doxblock.enabled false
out=$(bash "$DX" doctor "$BOX" 2>&1); [ $? = 1 ] && grep -q 'sets hook.doxblock.enabled = false' <<<"$out"; check $? 'doctor finds a repo that switches it off'
git -C "$R" config --unset hook.doxblock.enabled
git -C "$R" config hook.doxblock.command true
out=$(bash "$DX" doctor "$BOX" 2>&1); [ $? = 1 ] && grep -q 'sets hook.doxblock.command' <<<"$out"; check $? "doctor finds a repo that replaces the hook's command"
git -C "$R" config --unset hook.doxblock.command
git -C "$R" config hook.doxblock.event ''
out=$(bash "$DX" doctor "$BOX" 2>&1); [ $? = 1 ] && grep -q 'sets hook.doxblock.event' <<<"$out"; check $? "doctor finds a repo that empties the hook's event"
git -C "$R" config --unset-all hook.doxblock.event

echo "# uninstall"
out=$(bash "$DX" uninstall 2>&1); [ -n "$(git config --global --get hook.doxblock.command)" ]; check $? 'uninstall without --apply changes nothing'
out=$(bash "$DX" uninstall --apply 2>&1); check $? 'uninstall --apply succeeds'
[ -z "$(git config --global --get hook.doxblock.command)" ] && [ -z "$(git config --global --get hook.doxblock.event)" ]
check $? '...and takes the hook out of the config'
bad_commit
push 'x' pushed; check $? '...after which pushes are not checked'
out=$(bash "$DX" doctor 2>&1); [ $? = 1 ] && grep -q "isn't in git's global config" <<<"$out"; check $? 'doctor says it is not installed'

printf '\n%s of %s passed\n' "$((n - fails))" "$n"
[ "$fails" = 0 ]
