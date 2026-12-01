#!/usr/bin/env bash
# session-start.sh: a SessionStart hook. Prints one line, only when something is wrong:
# - git is older than 2.54, which runs hooks set in git's config;
# - the hook isn't set up, or git's config points at something other than the copy setup writes;
# - that copy is missing, or older than this plugin;
# - git's global config switches the hook off;
# - private names is on and the GitHub CLI isn't installed, so checked pushes would be refused.
# Otherwise it prints nothing. It always exits 0, so it can never stop a session starting.
set -u
HERE=$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd) || exit 0
# shellcheck source=../skills/doxblock/scripts/config.sh
. "$HERE/../skills/doxblock/scripts/config.sh" 2>/dev/null || exit 0
cat >/dev/null 2>&1 || true

said=""
say() { said="${said:+$said; }$1"; }

if ! git_at_least 2 54; then
  say "git is $(git_version), and doxblock needs 2.54 or later, so pushes aren't checked until git is updated"
else
  cmd=$(git config --global --get hook.doxblock.command 2>/dev/null || true)
  if [ -z "$cmd" ]; then
    say "it isn't set up, so pushes to public repos aren't checked (the user can say \"set up doxblock\")"
  elif [ "$cmd" != "$(hook_command)" ]; then
    say "git's config runs a different hook command from the one setup writes (\"set up doxblock\" fixes it)"
  elif [ ! -f "$(hook_script)" ]; then
    say "the hook copy git runs is missing, so pushes fail their check (\"set up doxblock\" puts it back)"
  elif ! cmp -s "$HERE/../skills/doxblock/scripts/doxblock.sh" "$(hook_script)"; then
    say "the hook copy git runs differs from this version of the plugin (\"set up doxblock\" shows the change and refreshes it)"
  fi
  case "$(lower "$(git config --global --get hook.doxblock.enabled 2>/dev/null || true)")" in
    false|no|off|0) say "hook.doxblock.enabled is false in git's global config, so pushes aren't checked" ;;
  esac
fi
if [ -n "$(cfg_problems)" ]; then
  say "the settings file has mistakes, so pushes to public repos are refused until they're fixed (\"check doxblock\" lists them)"
fi
if [ "$(on_off "$(cfg "private names")" on)" = on ] && ! command -v "${DOXBLOCK_GH:-gh}" >/dev/null 2>&1; then
  say "the GitHub CLI isn't installed, so pushes to public repos will be refused until it is, or until 'private names: off' is set"
fi

if [ -n "$said" ]; then
  printf 'doxblock: %s. Mention this to the user once; change nothing without their yes.\n' "$said"
fi
exit 0
