# doxblock settings

The settings file is `~/.doxblock/config.md`. Set `DOXBLOCK_HOME` to keep the doxblock folder
somewhere else; the file is then `config.md` there. The hook git runs reads the folder it was
installed into, whatever `DOXBLOCK_HOME` says later, so run setup again after moving it.

It's plain markdown: `## ` headings, and one `- ` item per line under each. Headings and keys match
in any case, and a heading may end in a colon. A value may be wrapped in backticks, which are
dropped. Lines that are only a code fence are ignored, and what's between them is read. A
`## Notes` section is yours for anything. Nothing in the file is ever run.

A mistake that would quietly switch a check off refuses every push until it's fixed: a heading or
setting doxblock doesn't know, a line under a heading that isn't a `- ` item, a path that isn't
absolute, a pattern without backticks. `doctor` lists them, with line numbers.

With no file at all, the defaults below apply.

```markdown
## Settings
- private names: on
- attribution: on
- last-drinks notes: auto
- guard: on
- private terms: ~/.doxblock/private-terms.txt

## Public identities
- 12345678+jane@users.noreply.github.com
- noreply@github.com

## Personal terms
- Jane Example
- jane@example.com

## Paths
- D:/work
- ~/clients

## Patterns
- ticket ids: `ACME-[0-9]+`

## Message patterns
- `^wip( |$)`

## Accounts
- acme-labs

## Public repos
- jane/website

## Allowed names
- test-app
```

## Settings

| Key | Default | What it does |
|---|---|---|
| `private names` | `on` | Refuses the names of your private and internal GitHub repos. Needs the GitHub CLI, signed in: the names are read with your login on every checked push, and saved in `private-repos.txt` in the doxblock folder for when GitHub can't be reached. The saved copy is used for up to a week; with neither gh nor a recent copy, a push to a public repo is refused. `off` skips the check |
| `attribution` | `on` | Refuses commit and tag messages with a `Co-Authored-By` line naming an AI tool, an AI tool's commit address, or a "Generated with" line naming one, and an AI tool's address as author, committer or tagger. A human co-author passes |
| `last-drinks notes` | `auto` | Refuses message lines starting `WIP:`, `Branch:`, `State:` or `Next:`, the handoff lines the Last Drinks plugin writes when it parks a branch. `auto` is on when Last Drinks has a settings file |
| `guard` | `on` | The Claude Code hook that stops an agent getting past the check (SECURITY.md). The guard refuses an agent's edit that turns it off, so turn it off yourself |
| `private terms` | `~/.doxblock/private-terms.txt` | A file of terms to refuse, one per line, saved as UTF-8. A line that is `#`, or starts `# `, is a comment; `#acme` is a term. Kept outside every repo and never printed. Naming a file that doesn't exist, or one saved as UTF-16, refuses every push, so a typo can't switch it off |

## Lists

| Heading | What each item is |
|---|---|
| `Public identities` | An email a public commit may carry as author, committer or tagger. `*@example.org` allows a whole domain. With none listed, any `@users.noreply.github.com` address and `noreply@github.com` pass |
| `Personal terms` | Plain text to refuse: your name, a personal email, a profile link. Matched anywhere, even inside a longer word, and in commit author and committer names and branch and tag names too: list the name you commit under only if your public commits use another one |
| `Paths` | A folder whose path must not appear: `/srv/x`, `~/clients`, `$HOME/clients`, `D:/work`, or a whole drive, `D:`. Matched in its Windows, Git Bash, WSL, Cygwin and Unix forms. Your home folder is always checked, in every OS's form |
| `Patterns` | An extended regular expression to refuse in file contents, file names, messages, names and branch and tag names, in backticks, with an optional label: ``- label: `regex` ``. A pattern that doesn't compile, or that matches an empty line, refuses every push until it's fixed |
| `Message patterns` | The same, for commit and tag messages only |
| `Accounts` | GitHub organisations whose private repo names are refused too. Your own account and the remote's owner are always included |
| `Public repos` | `owner/repo` of public repos, for when neither an anonymous check nor gh can reach GitHub. Without an entry, such a push is refused |
| `Allowed names` | Private repo names not to refuse, for generic ones that turn up in ordinary text |

Matching ignores case for ASCII letters only. Plain terms are matched as written; only `Patterns`
and `Message patterns` are regular expressions. A private repo name with a hyphen, underscore or
dot counts wherever it appears; a plain word, or a name starting with a dot (`.github`), only as
`owner/name`.
