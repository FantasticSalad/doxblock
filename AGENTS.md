# Repository work

Work on a branch, never directly on the default branch. Run `bash tests/run-all.sh` before every
commit, and `claude plugin validate --strict .` when the manifests, hooks or the skill change.

Everything outside `docs/internal` must be fit to publish at every commit: no personal names,
paths, machines or private repository names. `tests/public-scan.sh` checks it on every run.
Public files never link into `docs/internal`.

Use synthetic fixtures only: the tests build throwaway repos, git config files and home folders in
a temporary folder. Don't change user settings, git's global config, rewrite published history,
or publish a release; publication is separately gated, and `docs/internal` holds the release
record.

Keep the scripts working on bash 3.2: no negative array indexes, no `${var,,}` or `${var^^}`, no
`mapfile`, no associative arrays, arrays declared with `local -a name; name=(...)`, and an empty
array expanded as `${a[@]+"${a[@]}"}`. Pass git a canonical path (`canon`): Git Bash doesn't
convert a `/c/...` path that holds an apostrophe. awk regexes use no `{n,m}`, and sed scripts no
`\r` or other GNU-only escapes. Built-in grep patterns avoid `\b` and needless backslashes.

Cloud sessions work only on their assigned branch and end with a commit note: Branch, State,
Checks, Next.
