# Security

## What this defends against

doxblock defends against **accidental publication** by the user or their agents: a personal or
private detail reaching a public GitHub repo in a push from this machine. It does not defend
against someone set on getting past it, which includes an agent that has decided to.

1. **Personal details in a public commit:** an email that isn't one of the user's public
   identities, their name, their home folder's path, or another personal term.
2. **Private names in a public commit:** the names of the user's private repos, and terms they
   keep in a private list (clients, projects, code names).
3. **AI attribution the user didn't mean to publish:** `Co-Authored-By` and "Generated with"
   lines naming an AI tool.
4. **A refusal leaking what it caught.** A refusal printed in an agent's session lands in that
   session's transcript. Printing the matched line would copy the private term there.
5. **A wrong guess about visibility.** Treating a public repo as private lets a push through
   unchecked.
6. **An agent getting round the check** when a push is refused and the user wants it pushed.
7. **The install switching off other hooks.** A global `core.hooksPath` replaces every repo's own
   hooks; a repo with its own hooks path silently skips a global one.

## Controls

| Risk | Control | Kind |
|---|---|---|
| 1, 2, 3 | A pre-push hook, set in git's global config, checks what a push would add to a public GitHub repo: every commit no branch or tag of the remote (or of a public remote such as a fork's upstream) already holds, the names of new branches and tags, and annotated tags. Identities go against an allow list; names, messages, added and renamed file names and every added line against the user's terms, home folder forms, paths, patterns, private repo names and the attribution rules | Enforced by git on every push from the machine; tested |
| 1, 2, 3 | The hook reads commits with options that override the user's and the repo's config: merges against each parent (`--diff-merges=separate`), every file as text (a `-diff` or `binary` attribute can't hide one; lines with NUL bytes are skipped), fixed prefixes, no external or text-converted diffs, and replace refs ignored | Enforced, tested |
| 1, 2, 3 | Remotes are recognised by host in any case and on any port, SSH host aliases are followed with `ssh -G`, and gists always count as public. An SSH host that doesn't resolve, a ref pointing at a file or folder, and a commit list git can't produce all refuse the push | Enforced, tested |
| 1 | With no identities configured, only GitHub noreply addresses pass, and with attribution on, an AI tool's commit address is refused even then | Enforced, tested |
| 2 | The private and internal repo names of the user's gh login, the remote's owner and any listed accounts are read from GitHub on every checked push. A saved copy stands in for up to a week; after that, or with none, the push is refused, not half-checked | Enforced, tested |
| 4 | Findings print as places (commit, file, line, kind). The matched text prints only with `scan --show`, which the skill tells agents never to run. An identity finding doesn't print the email, a new branch or tag is named only by kind, and a file whose name matches anything is "(a flagged file name)" | Enforced, tested; `--show` rule is an instruction |
| 5 | A repo counts as public when an anonymous `git ls-remote` can read it, run in an empty folder with an empty home and without the user's or the system's git config, so no URL rewrite, credential, `.netrc` or extra header changes the answer. "Not found" and a credentials prompt mean private; anything else is unknown. Unknown falls to gh, then the `public repos` list, then a refusal | Enforced, tested |
| 6 | A Claude Code PreToolUse hook on the Bash and PowerShell tools refuses: a push with `--no-verify`; `git send-pack` and `http-push`; `git -c` or `--config-env` with a `hook.*`, `core.hooksPath` or `include` key; a `git config` write to them; those keys through `GIT_CONFIG_COUNT`/`KEY`/`VALUE` or `GIT_CONFIG_PARAMETERS`; a push with `GIT_CONFIG_GLOBAL`, `GIT_CONFIG_SYSTEM`, `HOME`, `XDG_CONFIG_HOME` or a `DOXBLOCK_` variable set or unset for it, or under `env -i`, `env -` or `env -u`; and text written into a git config file that adds hooks or includes. It reads commands by position, after joining continued lines, inside `bash -c` too | Enforced for Claude Code's tools; tested |
| 6 | The same hook on Edit, Write, MultiEdit and NotebookEdit refuses an edit of a git config file (`.gitconfig`, `.gitconfig-*`, `.git/config`, `git/config`) that touches hooks or includes, and an edit of doxblock's settings that turns the guard off | Enforced, tested |
| 6 | The hook copy git runs reads the settings of the folder it was installed into, and ignores `DOXBLOCK_HOME`, `DOXBLOCK_GH` and `DOXBLOCK_TEST_PRIVATE_NAMES` from the environment | Enforced, tested |
| 6 | The skill tells the agent to fix the commits and never get past the check, and that only the user decides to publish what it refuses | Instruction; eval-tested |
| 7 | The hook is set with `hook.doxblock.command` and `hook.doxblock.event` (git 2.54+), which run beside each repo's own hooks, whatever hooks path the repo or the user sets | Enforced by git; tested with a repo-local and a global hooks path |
| all | It fails closed: when it can't tell whether a repo is public, can't read the private repo names, can't compile a pattern, finds a mistake in the settings file (an unknown heading or setting, a line that isn't an item, a relative path, a pattern without backticks), or can't use the private terms file (missing, or UTF-16), the push is refused with the reason | Enforced, tested |

## What the controls can't stop

- **The switches.** Each of these gets past the hook, and the install tests check that each still
  does, so this list stays true: `git push --no-verify`; `hook.doxblock.enabled=false` or
  `hook.pre-push.enabled=false` in a repo's config; a repo's own `hook.doxblock.command` or an
  empty `hook.doxblock.event`; the same through `git -c`; the same through
  `GIT_CONFIG_COUNT`/`KEY`/`VALUE` in the environment; `GIT_CONFIG_GLOBAL` (or `HOME`) pointed
  somewhere without the hook; and `git send-pack`, which runs no hooks. `doctor` with the folders
  that hold the user's repos finds the repo-level ones. The guard narrows them for Claude Code only.
- **Ways round the guard.** It reads the command text. A script file that runs the push, a git
  alias that adds `--no-verify`, a variable built up in pieces, a file written by a tool it doesn't
  watch, another agent, or the user's own terminal all get past it. It's a seatbelt against a
  hurried agent, not a sandbox.
- **The plugin's own folder.** Outside the installed hook, `DOXBLOCK_HOME`, `DOXBLOCK_GH` and
  `DOXBLOCK_TEST_PRIVATE_NAMES` change what a manual `scan` reads. The hook ignores them.
- **Text written to dodge a pattern:** a name with a letter swapped, an email split across lines,
  a path in an unusual encoding, a name written another way (`jane-example` for `Jane Example`).
  Matching ignores case for ASCII letters only, so list an accented name in each case it's used.
- **Binary files' contents,** and any line holding a NUL byte.
- **Publication without a push from this machine:** changing a repo's visibility, editing on
  GitHub's website, pull request and issue text, gists made on the website, a cloud agent's own
  push, release files and packages, a fork made public.
- **Commit dates and time zones,** which can say where someone is.
- **Hosts other than GitHub,** GitHub Enterprise included, which are never checked.
- **Details the user didn't list.** Apart from the home folder, private repo names and the
  attribution rules, it only knows what the settings tell it.
- **Very large accounts.** The private repo names come from `gh repo list` with a limit of 20,000
  per account.

## Data it holds

- **The private terms file** is the most sensitive thing it touches. It lives outside every repo,
  the plugin never syncs, copies or prints it, and the skill tells agents never to read it.
- **The saved list of private repo names** (`private-repos.txt` in the doxblock folder) is refreshed
  on each checked push, so the check still works when GitHub can't be reached. It never leaves the
  machine.
- **Network:** only GitHub. An anonymous `git ls-remote` of the remote's repo, and gh calls with
  the user's own login for the repo's visibility, the login itself, and the private repo names of
  the user, the remote's owner and any listed accounts. No telemetry.

## Reporting a problem

Please use a private security advisory on this repository (Security, then "Report a
vulnerability"), not a public issue.

## Decision log

### 0.1.1: the README's test push is a dry run

- **Problem.** The README's way to see a refusal was a commit that names your home folder,
  followed by a real `git push` to one of your public repos. If setup had failed without anyone
  noticing, that push would publish the very detail doxblock exists to keep out.
- **Options.** Keep the real push and warn about it; test against a local bare repo, which
  doxblock doesn't treat as public; or use `git push --dry-run`.
- **Decision.** `git push --dry-run`. Git runs the pre-push hook for a dry run, so the check and
  its refusal are the same, and nothing is sent either way.
- **Verification.** On git 2.55 with the hook installed, a dry-run push to a public GitHub repo
  of a commit whose message named the home folder was refused with the same findings as a real
  push, and the remote's main didn't change.

### 0.1.0: a step that fails inside the scan refuses the push

- **Problem.** CI's second Windows pass runs from a temporary folder written with backslashes
  (`D:\a\_temp\...`). awk's `-v` reads backslashes as escapes, so the folder for the pattern files
  became `D:<bell>_temp...`, awk failed, no pattern file existed, and the scan reported nothing
  found: a failure that passed the push.
- **Options.** Fix the path; or fix it and make every step that builds patterns or labels findings
  refuse the push when it fails.
- **Decision.** Both. Paths reach awk through the environment, never `-v`; the work folder's path
  is made canonical; and building the patterns, sorting them by kind, labelling hits and printing
  findings each refuse on failure.
- **Verification.** A test scans with a temporary folder whose path holds backslashes (Windows'
  own form there, a name with `\a` in it elsewhere). The committed version before the fix passed
  that push with exit 0; the fixed one refuses it.

### 0.1.0: the independent review's findings

- **Problem.** An independent review before release, reproducing each finding in throwaway repos,
  found pushes that published unchecked material without any of the switches above: GitHub remotes
  not recognised (an uppercase host, a port, an SSH host alias, a gist); branch and tag names never
  checked; a remote with many branches overflowing Windows' command line, so `git rev-list` failed
  and the hook passed everything; text hidden by a repo's `-diff` attributes, a replace ref or the
  user's `log.diffMerges`; tags on blobs and trees; settings silently lost to a byte-order mark,
  UTF-16, a code fence, a colon in a heading or a missing bullet; the hook copy reading settings
  from whatever `DOXBLOCK_HOME` a later shell had; and test variables that could switch checks off.
  It also found the "anonymous" check using the user's URL rewrites, already-public commits
  re-checked (which broke ordinary pull request work), a file name printing the term it held, and
  a guard that missed the PowerShell tool and continued lines, refused every git config edit,
  blocked ordinary commands, and took over 20 seconds on long ones.
- **Options.** Document each as a limit; fix what can be fixed and fail closed where it can't.
- **Decision.** Fix and fail closed, as the controls table now says. Commits already held by any
  branch or tag of the remote, or by a public remote such as an upstream, aren't checked again. The
  guard is one awk pass that reads commands by position. Settings mistakes refuse every push until
  they're fixed. A private repo name starting with a dot (`.github`) counts only as `owner/name`,
  and an `Allowed names` list skips generic ones.
- **Verification.** A test for each reproduced finding, in `tests/doxblock.test.sh`,
  `tests/install.test.sh` and `tests/hooks.test.sh`; the guard refuses a `--no-verify` after 80
  chained commands in under a second on Windows.

### 0.1.0: the hook lives in git's config, not core.hooksPath

- **Problem:** a machine-wide pre-push hook has to run in every repo. A global `core.hooksPath`
  switches off every repo's own hooks, and a repo that sets its own hooks path (as husky does)
  silently skips the global one.
- **Options:** a global `core.hooksPath` that passes every other hook through; a hook in each
  repo's `.git/hooks`, chained, with `init.templateDir` for new clones; git 2.54's hooks defined in
  config.
- **Decision:** the config hook only, with git 2.54 a stated requirement. It runs beside each
  repo's own hook and beside any hooks path. A per-repo fallback for older git can come later if
  people need it.
- **Verification:** `tests/install.test.sh` pushes through the real hook with a repo-local and a
  global hooks path set, from a home folder with a space and an apostrophe, and checks both hooks
  ran and a bad push is still refused.

### 0.1.0: the hook command is single-quoted

- **Problem:** git runs a config hook's command through the shell. An unquoted path with an
  apostrophe broke with "unexpected EOF"; the push was refused, so it failed closed, but nothing
  could be pushed.
- **Options:** double quotes (break on `$` and backticks); a wrapper with no spaces in its path;
  single quotes with each apostrophe escaped.
- **Decision:** single quotes, `'\''` for an apostrophe. The hook git calls is a copy in the
  doxblock folder, because the plugin's own folder moves on every update.
- **Verification:** the install tests run from `o'brien home`, and on Windows CI the whole suite
  runs again from a folder with a space and an apostrophe.

### 0.1.0: a refusal prints places, never text

- **Problem:** the private gate this came from printed up to 140 characters of each matching line.
  In an agent's session, that copies the private term into the transcript.
- **Options:** print the line; print it masked; print only where.
- **Decision:** commit, file, line and kind. `scan --show` prints the text for the user's own
  terminal, and the skill tells agents never to run it. A file whose name was flagged is
  "(the flagged file)" in its lines' places.
- **Verification:** tests check the term, the email and a flagged file name are absent from the
  output, and present with `--show`.

### 0.1.0: visibility is asked anonymously first, and unknown refuses

- **Problem:** the private gate counted a repo as public only when gh said so or a tracked list
  named it; otherwise the push went unchecked. Without gh, every public repo looked private.
- **Options:** gh only; the list only; an anonymous read first.
- **Decision:** an anonymous `git ls-remote` in an empty folder with an empty home, without the
  user's or the system's git config and with prompts off, so no saved login, URL rewrite or extra
  header can change the answer. Then gh, then the list, then refuse. Only "Repository not found"
  and a credentials prompt count as private; a 403 or a network error is unknown.
- **Verification:** unit tests on the classifier; network tests against a public repo and a
  missing one (in CI); tried on Windows with Git Credential Manager installed, where a private
  repo read as not public in half a second with no prompt.

### 0.1.0: attribution means AI-named lines only

- **Problem:** the private gate refused any `Co-Authored-By`, which also refuses a human co-author.
- **Options:** any co-author; AI-named co-authors and "Generated with" lines; off by default.
- **Decision:** on by default, AI-named only, in commit and tag messages, not in files. A
  `message patterns` entry restores the stricter rule for anyone who wants it.
- **Verification:** tests: an AI trailer, an AI tool's commit address and a "Generated with" line
  are refused; a human co-author and the same text in a file pass; `attribution: off` passes.

### 0.1.0: the guard covers Bash and git config edits

- **Problem:** a refused push invites an agent to reach for `--no-verify` or a config switch.
- **Options:** instructions only; a guard on push commands; a guard on push commands, config
  writes and edits of git config files.
- **Decision:** the widest, on by default (`guard: off` turns it off, and the guard refuses an
  agent's edit that does that). It reads the command text, split at `;`, `&`, `|` and brackets
  after joining continued lines, looks only at words in a command's position, and fails open on
  input it can't read. It also refuses a push with `HOME`, `GIT_CONFIG_GLOBAL` or `DOXBLOCK_`
  variables set or cleared, since those can hide the hook or change its settings.
- **Verification:** `tests/hooks.test.sh`, with payloads in Claude Code's own shape: 34 commands
  refused, 20 allowed (reads, dry runs, `--no-verbose`, a commit's `--no-verify`, text that only
  mentions a push), 11 edits.
