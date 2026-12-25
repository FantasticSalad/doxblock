#!/usr/bin/env bash
# Runs every test suite. Exit 0 only when all pass.
#
#   bash tests/run-all.sh
#
# DOXBLOCK_NETWORK_TESTS=1 adds two checks against GitHub. DOXBLOCK_REQUIRE_HOOK_TESTS=1 makes
# the install suite fail, rather than skip, on git older than 2.54.
set -u
HERE=$(cd "$(dirname "$0")" && pwd)
status=0
for t in frontmatter.test.sh doxblock.test.sh install.test.sh hooks.test.sh public-scan.sh; do
  printf '\n### %s\n' "$t"
  bash "$HERE/$t" || status=1
done
if [ "$status" = 0 ]; then printf '\nAll suites passed.\n'; else printf '\nA suite failed.\n'; fi
exit "$status"
