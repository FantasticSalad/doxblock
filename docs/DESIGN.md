# Design

## A hook in git, not in the agent

The thing to stop is a push, and pushes come from everywhere: the user's terminal, Claude Code,
other agents, editors, scripts. Only git sees all of them, so the check is a git hook. The Claude
Code parts (the skill, the guard and the session-start line) set it up, explain it and stop one
agent from getting round it, but the hook doesn't depend on them.

## Hooks from git's config

Git 2.54 added hooks defined in config: `hook.<name>.command` and `hook.<name>.event`. A hook set
in the global config runs in every repo, beside the repo's own hook for the same event, and
whatever hooks path the repo or the user sets. Before that, a machine-wide hook meant a global
`core.hooksPath`, which switches off every repo's own hooks and is skipped by any repo that sets
its own. Requiring git 2.54 costs some Linux users a git update; the README says how.

Git runs the command through the shell, so the path is single-quoted, and the hook git runs is a
copy in the doxblock folder: the plugin's folder moves on every update, and git's config would be
left pointing at a folder that's gone. The session-start line says when the copy is out of date,
and setup shows what changes before replacing it. Nothing replaces it silently.

## Fixed patterns, no model

A check that runs on every push has to be fast, free and predictable, and has to work offline as
far as it can. Every finding is a pattern match the user can read in the settings file. A model
would catch more, and would also be slower, cost usage, and be impossible to reason about when it
let something through.

## Public is decided by asking GitHub as nobody

The question that matters is whether a stranger can read the repo. An anonymous `git ls-remote`
asks exactly that, needs no login and no gh, and answers in under a second. Credential helpers are
reset and prompts are off, and it runs outside any repo, so a saved login can't make a private
repo look public. gh and the `public repos` list are for when GitHub can't be reached that way.
When nothing can say, the push is refused: the costly mistake is calling a public repo private.

## Only what's new

A push is checked for the commits no branch or tag of the remote holds yet, asked live with
`ls-remote` and as last fetched, and that no public remote you've fetched (a fork's upstream)
holds either. One `git rev-list --stdin` works it out, so a remote with thousands of branches
can't overflow a command line. History that's already public isn't checked again: merging the
public main into a branch doesn't re-check other people's commits, an old leak doesn't block
every push until it's cleaned up, and a file whose name was a problem can still be deleted. The
names of new branches and tags are checked too, since a push publishes them.

## Git's output, pinned

What `git log` shows depends on settings the user or the repo controls: `log.diffMerges`,
`diff.noprefix`, a `-diff` attribute, a replace ref, signature display. The hook passes options
that override each, and reads every file as text, skipping only lines with NUL bytes, so nothing
in the repo can hide a line from it.

## Places, not text

A refusal in an agent's session goes into the transcript, and the matched text is often the very
thing that should stay private. So findings print as places, and the text only with `--show`, for
the user's own terminal.

## The settings file

A markdown file in the user's home folder, read with awk and never run, like the other plugins in
the same catalogue. Lists are `- ` items under `## ` headings, so a regex can hold any character
without escaping rules for the file format. The private terms file is separate, so the settings
file can be shown, shared or synced without the terms in it.

A settings file is easy to get slightly wrong, and for this tool slightly wrong means a check
quietly off. So it's checked as well as read: an unknown heading or setting, a line that isn't an
item, a relative path or a pattern without backticks refuses every push, and `doctor` names the
line. A byte-order mark, a colon after a heading and a code fence around the whole thing are
simply accepted.

The hook copy marks itself as installed, and then reads the settings of the folder it was
installed into and ignores the environment variables that steer a manual run, so a shell that
sets `DOXBLOCK_HOME` differently can't change what a push is checked against.

## bash 3.2, and no jq or Python

macOS still ships bash 3.2, and a hook that needs an extra runtime fails on the machine that lacks
it. The scripts use bash, git, grep, sed and awk only, and avoid features that differ between the
GNU and BSD tools: no awk intervals, no GNU-only sed escapes, no `\b` in built-in patterns, and no
needless backslashes, which newer GNU grep warns about.

## Origin

This plugin is the public form of a pre-push gate its author has run on their own machines since
November 2026.

| Private gate | This plugin | Why |
|---|---|---|
| The author's identities, name, account and folders written into the script | `public identities`, `personal terms`, `accounts` and `paths` settings; the home folder built in | A stranger's details aren't the author's |
| The author's workflow wording (machine labels, internal doc names, handoff lines) | `patterns` and `message patterns` settings; Last Drinks' handoff lines as an optional set | Nobody else uses those words |
| Any `Co-Authored-By` refused | AI-named attribution lines only, on by default | Human co-authors are normal in public repos |
| Installed with a global `core.hooksPath` | A hook in git's global config (git 2.54+) | It doesn't switch off anyone's other hooks |
| Public only when gh or a tracked list said so; otherwise unchecked | An anonymous check first, then gh, then a list, then a refusal | Works without gh, and fails closed |
| A refusal printed the matching line | Places only; `--show` for the user's terminal | The refusal lands in agents' transcripts |
| bash 4 features | bash 3.2 | macOS |
| No guard for agents | A PreToolUse guard against the usual bypasses | Agents reach for `--no-verify` when a push fails |
