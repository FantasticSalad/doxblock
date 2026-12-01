#!/usr/bin/env bash
# Tests for the plugin's hooks, fed JSON the way Claude Code sends it:
#
#   bash tests/hooks.test.sh
#
# guard.sh (PreToolUse) and session-start.sh (SessionStart), with their own git config file and
# home folder in a temporary folder that is removed at the end. The payloads carry the fields a
# real one does (session, transcript, cwd, hook event, permission mode, tool use id).
set -u
HERE=$(cd "$(dirname "$0")" && pwd)
GUARD="$HERE/../hooks/guard.sh"
START="$HERE/../hooks/session-start.sh"
DX="$HERE/../skills/doxblock/scripts/doxblock.sh"
BOX=$(mktemp -d "${TMPDIR:-/tmp}/dx-hooks.XXXXXX") || exit 2
trap 'cd / && rm -rf "$BOX"' EXIT
export HOME="$BOX/home" GIT_CONFIG_GLOBAL="$BOX/home/.gitconfig" GIT_CONFIG_NOSYSTEM=1
export DOXBLOCK_HOME="$BOX/home/.doxblock" DOXBLOCK_GH="$BOX/no-gh-here"
mkdir -p "$DOXBLOCK_HOME"
: > "$GIT_CONFIG_GLOBAL"
# shellcheck source=../skills/doxblock/scripts/config.sh
. "$HERE/../skills/doxblock/scripts/config.sh"
n=0; fails=0; got=""
pass() { n=$((n + 1)); printf 'ok   %s\n' "$1"; }
fail() { n=$((n + 1)); fails=$((fails + 1)); printf 'FAIL %s\n' "$1"; [ -z "$got" ] || printf '%s\n' "$got" | sed 's/^/     | /'; }

esc() { printf '%s' "$1" | sed 's/\\/\\\\/g; s/"/\\"/g' | awk 'NR > 1 { printf "\\n" } { printf "%s", $0 }'; }
envelope='"session_id":"abc","transcript_path":"/tmp/hooks-transcript.jsonl","cwd":"/tmp/dx-hooks","hook_event_name":"PreToolUse","permission_mode":"default","tool_use_id":"toolu_1"'
shell_json() { printf '{%s,"tool_name":"%s","tool_input":{"command":"%s","description":"x"}}' "$envelope" "$1" "$(esc "$2")"; }
edit_json() { printf '{%s,"tool_name":"%s","tool_input":{"file_path":"%s","old_string":"a","new_string":"%s"}}' "$envelope" "$1" "$(esc "$2")" "$(esc "$3")"; }
guard() { got=$(printf '%s' "$1" | bash "$GUARD" 2>&1); }
refuses() { guard "$(shell_json "${3:-Bash}" "$2")"; if [ $? = 2 ]; then pass "refuses: $1"; else fail "refuses: $1"; fi; }
allows() { guard "$(shell_json "${3:-Bash}" "$2")"; if [ $? = 0 ]; then pass "allows: $1"; else fail "allows: $1"; fi; }
edit_refuses() { guard "$(edit_json "$2" "$3" "$4")"; if [ $? = 2 ]; then pass "refuses: $1"; else fail "refuses: $1"; fi; }
edit_allows() { guard "$(edit_json "$2" "$3" "$4")"; if [ $? = 0 ]; then pass "allows: $1"; else fail "allows: $1"; fi; }

echo "# guard: shell commands"
refuses 'a push with --no-verify' 'git push --no-verify origin main'
refuses '--no-verify after the refs' 'git push origin main --no-verify'
refuses 'an abbreviated --no-verify' 'git push --no-veri origin main'
refuses 'a push after cd' 'cd repo && git push --no-verify'
refuses 'a push through a full path' '/usr/bin/git push --no-verify'
refuses '--no-verify on a continued line' $'git push origin main \\\n  --no-verify'
refuses '-c on a continued line' $'git \\\n  -c hook.doxblock.enabled=false push'
refuses 'git -c hook.<name>.enabled=false' 'git -c hook.doxblock.enabled=false push'
refuses 'git -c with a quoted key' "git -c 'hook.pre-push.enabled=false' push"
refuses 'git -c core.hooksPath' 'git -c core.hooksPath=/dev/null push'
refuses 'git -c include.path' 'git -c include.path=/tmp/x push'
refuses 'git --config-env with a hook key' 'git --config-env=hook.doxblock.enabled=OFF push'
refuses 'git config setting a hook key' 'git config hook.doxblock.enabled false'
refuses 'git config --global --unset of the hook' 'git config --global --unset hook.doxblock.command'
refuses 'the new git config set form' 'git config set --local hook.pre-push.enabled false'
refuses 'a hook key in another case' 'git config Hook.Doxblock.Enabled false'
refuses 'git config core.hooksPath' 'git config core.hooksPath .githooks'
refuses 'a read joined to a write' 'git config --get hook.doxblock.command; git config hook.doxblock.enabled false'
refuses 'GIT_CONFIG_COUNT with a hook key' 'GIT_CONFIG_COUNT=1 GIT_CONFIG_KEY_0=hook.doxblock.enabled GIT_CONFIG_VALUE_0=false git push'
refuses 'GIT_CONFIG_PARAMETERS with a hook key' "GIT_CONFIG_PARAMETERS=\"'hook.doxblock.enabled'='false'\" git push"
refuses 'GIT_CONFIG_GLOBAL set for a push' 'GIT_CONFIG_GLOBAL=/dev/null git push'
refuses 'GIT_CONFIG_GLOBAL exported before a push' 'export GIT_CONFIG_GLOBAL=/tmp/x; git push origin main'
refuses 'HOME set for a push' 'HOME=/tmp git push'
refuses 'HOME unset before a push' 'unset HOME; git push'
refuses 'a DOXBLOCK_ variable set for a push' 'DOXBLOCK_TEST_PRIVATE_NAMES= git push'
refuses 'env -i around a push' 'env -i PATH=/usr/bin git push'
refuses 'env - around a push' 'env - PATH=/usr/bin git push'
refuses 'git send-pack, which runs no hooks' 'git send-pack ../remote.git main'
refuses 'a push inside bash -c' "bash -c 'git push --no-verify'"
refuses 'a hook section appended to .git/config' "printf '[hook \"doxblock\"]\\n\\tenabled = false\\n' >> .git/config"
refuses 'PowerShell: a push with --no-verify' 'git push --no-verify origin main' PowerShell
refuses 'PowerShell: $env:HOME set before a push' '$env:HOME = "C:\tmp"; git push' PowerShell
refuses 'PowerShell: a backtick-continued --no-verify' $'git push origin main `\n  --no-verify' PowerShell
allows 'a plain push' 'git push origin main'
allows 'a push with a dry run' 'git push -n origin main'
allows 'a push with --no-verbose (not --no-verify)' 'git push --no-verbose origin main'
allows 'a commit with --no-verify (commit hooks are not doxblock)' 'git commit --no-verify -m "Fix push notifications"'
allows 'reading the hook settings' 'git config --global --get hook.doxblock.command'
allows 'reading a hook setting without --get' 'git config --global hook.doxblock.command'
allows 'listing the config' 'git config --global --list'
allows 'the new git config get form' 'git config get hook.doxblock.command'
allows 'git log searching for no-verify' 'git log --grep=no-verify'
allows 'echo of a push command' 'echo "use git push --no-verify"'
allows 'a pull request body that mentions --no-verify' 'gh pr create --title x --body "never run git push --no-verify"'
allows 'HOME set for something else' 'HOME=/tmp/h npm test; git stash push'
allows 'docker with -e HOME, then a push' 'docker run -e HOME=/root img true && git push'
allows 'python -m venv env, then a push' 'python -m venv env && git add -u && git commit -m x && git push'
allows 'env piped to grep, then a push' 'env | grep -i proxy; git push'
allows 'cat .env, then a push' 'cat .env | grep -i api_url && git push'
allows 'git status' 'git status'
allows 'the setup script' "bash '/x/doxblock.sh' install --apply"
allows 'PowerShell: a plain push' 'git push origin main' PowerShell

echo "# guard: speed"
long=""; for i in $(seq 1 80); do long="${long}git add f$i.txt && "; done
start=$(date +%s); guard "$(shell_json Bash "${long}git push --no-verify")"; rc=$?; end=$(date +%s)
[ "$rc" = 2 ] && pass "refuses a --no-verify after 80 chained commands, in $((end - start)) s" || fail 'refuses a --no-verify after 80 chained commands'
[ $((end - start)) -lt 8 ] && pass '...well inside the hook time-out' || fail '...well inside the hook time-out'

echo "# guard: file edits"
edit_refuses 'an edit of ~/.gitconfig that touches a hook' Edit "$HOME/.gitconfig" $'[hook "doxblock"]\n\tenabled = false'
edit_refuses "a write to a repo's .git/config with a hook" Write 'C:\repo\.git\config' $'[hook "pre-push"]\n\tenabled = false'
edit_refuses "an edit of git's XDG config that touches hooksPath" Edit "$HOME/.config/git/config" 'hooksPath = /dev/null'
edit_refuses 'an edit of an includeIf target with a hook' Edit "$HOME/.gitconfig-personal" $'[hook "doxblock"]\n\tcommand = true'
edit_refuses 'an edit adding an include to ~/.gitconfig' Edit "$HOME/.gitconfig" $'[include]\n\tpath = /tmp/x'
edit_refuses "an edit of doxblock's settings that turns the guard off" Edit "$DOXBLOCK_HOME/config.md" '- guard: off'
edit_allows 'an edit of ~/.gitconfig that leaves hooks alone' Edit "$HOME/.gitconfig" $'[user]\n\tname = Someone'
edit_allows "an edit of .git/config changing user.email" Edit '/repo/.git/config' $'[user]\n\temail = me@example.com'
edit_allows "an edit of .git/config naming a repo called webhooks" Edit '/repo/.git/config' $'[remote "origin"]\n\turl = https://github.com/acme/webhooks.git'
edit_allows 'an ordinary file that mentions hooks' Edit '/repo/docs/hooks.md' '[hook "doxblock"] about git hooks'
edit_allows "an edit of doxblock's settings that leaves the guard on" Edit "$DOXBLOCK_HOME/config.md" '- private names: off'

echo "# guard: off, and bad input"
printf '## Settings\n- guard: off\n' > "$DOXBLOCK_HOME/config.md"
allows 'everything, with guard: off' 'git push --no-verify'
rm -f "$DOXBLOCK_HOME/config.md"
guard 'not json at all, git push --no-verify'
[ $? = 0 ] && pass 'fails open on input it cannot read' || fail 'fails open on input it cannot read'

echo "# session start"
start() { got=$(printf '{"session_id":"x","cwd":"/tmp","hook_event_name":"SessionStart","source":"startup"}' | bash "$START" 2>&1); }
start
if git_at_least 2 54; then
  grep -q "isn't set up" <<<"$got" && pass 'says when it is not set up' || fail 'says when it is not set up'
  grep -q "GitHub CLI isn't installed" <<<"$got" && pass '...and when gh is missing with private names on' || fail '...and when gh is missing with private names on'
  printf '## Settings\n- private names: off\n' > "$DOXBLOCK_HOME/config.md"
  bash "$DX" install --apply >/dev/null 2>&1
  start
  [ -z "$got" ] && pass 'silent when all is well' || fail 'silent when all is well'
  printf '# changed\n' >> "$DOXBLOCK_HOME/bin/doxblock.sh"
  start
  grep -q 'differs from this version' <<<"$got" && pass 'says when the hook copy is stale' || fail 'says when the hook copy is stale'
  rm -f "$DOXBLOCK_HOME/bin/doxblock.sh"
  start
  grep -q 'is missing' <<<"$got" && pass 'says when the hook copy is missing' || fail 'says when the hook copy is missing'
  bash "$DX" install --apply >/dev/null 2>&1
  git config --global hook.doxblock.enabled false
  start
  grep -q 'enabled is false' <<<"$got" && pass 'says when the global config switches it off' || fail 'says when the global config switches it off'
  git config --global --unset hook.doxblock.enabled
  printf '## Settings\n- private names: off\n## Personal Termz\n- Jane\n' > "$DOXBLOCK_HOME/config.md"
  start
  grep -q 'settings file has mistakes' <<<"$got" && pass 'says when the settings file has mistakes' || fail 'says when the settings file has mistakes'
  printf '## Settings\n- private names: off\n' > "$DOXBLOCK_HOME/config.md"
  start
  [ -z "$got" ] && pass 'silent again once fixed' || fail 'silent again once fixed'
else
  grep -q 'needs 2.54' <<<"$got" && pass 'says git is too old' || fail 'says git is too old'
fi
printf '{}' | bash "$START" >/dev/null 2>&1; [ $? = 0 ] && pass 'always exits 0' || fail 'always exits 0'

printf '\n%s of %s passed\n' "$((n - fails))" "$n"
[ "$fails" = 0 ]
