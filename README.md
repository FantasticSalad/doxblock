# doxblock

I publish a fair amount of code, and agents now do most of my committing and pushing. They'll sign
a commit with whatever email git hands them, and paste a path from my home folder into a README
without a flicker, because nobody told them I'd mind. Naming the private repo they borrowed a
function from is a favourite too. Telling them works for about a session. So I wrote a hook that
doesn't need telling, and I've since noticed I lean on it more than I lean on me.

doxblock is that hook with my particulars taken out. Git runs it before every push from your
machine, whether you typed the push or an agent did, and it refuses a push to a public GitHub repo
when any commit in it carries

- an email that isn't one of your public identities, as author, committer or tagger;
- your name, or anything else on your list of personal terms;
- the name of one of your private GitHub repos;
- your home folder's path, in any OS's spelling, or another folder you name;
- a `Co-Authored-By` or "Generated with" line naming an AI tool;
- a term from a private list that lives outside every repo and is never printed.

It says where it found each one (commit, file, line, and what kind of thing), and never the text
itself, so a refusal in an agent's session doesn't copy your private terms into the transcript.
Pushes to private repos, and to hosts other than GitHub, go through unchecked.

## Install and try it

You need git 2.54 or later (`git --version`). For the private repo name check, you also need the
[GitHub CLI](https://cli.github.com/), signed in with `gh auth login`.

In Claude Code, add the marketplace, then install the plugin:

    /plugin marketplace add FantasticSalad/doxblock
    /plugin install doxblock@doxblock

If you already use the [salad-bar](https://github.com/FantasticSalad/salad-bar) catalogue,
`/plugin install doxblock@salad-bar` does the same.

Start a new session, so the hooks load, then say:

    set up doxblock

Claude asks which emails you publish under, whether your real name is fine on public commits,
what else counts as personal, and which folders to watch besides your home folder. It writes the settings file, then shows you the
two `git config --global` commands that put the hook in place, and runs them when you say yes.

To see a refusal, go to a clone of one of your public repos and make a throwaway commit that
mentions your home folder:

    echo "notes are in $HOME/notes" > doxblock-test.txt
    git add doxblock-test.txt
    git commit -m "doxblock test"
    git push --dry-run

`--dry-run` runs the same check as a real push but sends nothing, so the test can't publish your
home folder even if the hook isn't working yet. The push is refused with a line like
`3c9d2a1 doxblock-test.txt:1: home folder path`. Drop the test commit with `git reset HEAD~1` and
delete `doxblock-test.txt`; anything else you were working on stays as it was. Then ask Claude to
push something with a problem in it, and watch it fix the commit instead of skipping the check.

If git lists what it would have pushed instead of refusing, the hook isn't in place: run `doctor`
(say "check doxblock") to see what's missing.

## What it never does

- **It never changes your commits, files or remotes.** It refuses the push and says where the
  problems are. Fixing them is up to you, or to Claude when you ask.
- **It never prints what it matched,** unless you run `scan --show` yourself, in your own terminal.
- **It never sends anything anywhere except GitHub,** and only to find out whether the remote is
  public and what your private repos are called (see Network).
- **It never lets an agent switch it off without a fight.** A Claude Code hook refuses the usual
  ways round it (`--no-verify`, `-c hook.…`, git config changes, environment tricks). It's a
  seatbelt, and [SECURITY.md](SECURITY.md) lists what gets past it.
- **It never changes git's config without your yes.** Setup shows the two commands first.

## Better with the rest of the salad bar

With [Last Drinks](https://github.com/FantasticSalad/last-drinks) installed too, a session close
runs doxblock's scan before it lands or parks a branch on a public repo. A finding keeps the
branch on your machine, unpushed, instead of a refused push halfway through the close. Each works
the same without the other.

## Requirements

- Claude Code with plugin support. Tested with 2.1.327.
- git 2.54 or later, which runs hooks set in git's config beside each repo's own hooks. Git for
  Windows and Homebrew are current. Ubuntu 24.04 ships 2.43 and Debian 13 ships 2.47, so on Linux
  you may need the git-core PPA or a newer distribution first.
- bash 3.2 or later: macOS's own bash, any Linux, or Git Bash on Windows.
- The GitHub CLI (`gh`), signed in, for the private repo name check. Without it, set
  `private names: off`.

## How a push is checked

1. **Is the remote a public GitHub repo?** doxblock recognises GitHub however the remote is
   written, SSH host aliases included, and treats every gist as public. It asks GitHub as nobody:
   an anonymous `git ls-remote`, without your git config, credentials or prompts, works only for a
   public repo. If GitHub can't be reached, it asks gh, then your `public repos` list. If none of
   them can say, the push is refused, because a wrong guess would publish unchecked.
2. **What's new?** The commits that no branch or tag on the remote already holds (nor a public
   remote you've fetched, such as the upstream of a fork), any annotated tags, and the names of new
   branches and tags.
3. **What's in them?** Author, committer and tagger emails against your public identities. Then
   names, messages, branch and tag names, the names of files added or renamed, and every added
   line against your terms, your private repo names, your home folder and paths, your patterns,
   and the attribution rules. Your repo's git settings can't hide a file from it. A binary file's
   name is checked; its contents aren't.
4. **Refuse or pass.** Any finding refuses the push, listed by place. Fix the commits that carry
   them (amend, or rewrite the older ones) and push again. A later commit that removes the text
   doesn't help: every commit in the push gets published.

If the check itself can't run (gh missing with private names on, a broken pattern, a mistake in
the settings file, a private terms file that isn't there), the push is refused and the message
says why. A typo in the settings can't quietly switch a check off.

## Settings

The settings file is `~/.doxblock/config.md` (`DOXBLOCK_HOME` moves the folder). Setup writes it;
you can edit it any time. A short example:

```markdown
## Public identities
- 12345678+jane@users.noreply.github.com
- noreply@github.com

## Personal terms
- Jane Example

## Paths
- D:/work
```

[settings.md](skills/doxblock/settings.md) has every setting and list: `private names`,
`attribution`, `last-drinks notes`, `guard`, `private terms`, and the lists for identities, terms,
paths, patterns, message patterns, accounts and public repos.

## Commands

Claude runs these for you through the skill. You can run them yourself too: the script is
`skills/doxblock/scripts/doxblock.sh` in the plugin, and setup keeps a copy at
`~/.doxblock/bin/doxblock.sh`.

| Command | What it does |
|---|---|
| `scan <repo> [<range>\|--all] [--show]` | Checks commits by hand: a range, or every commit and tag with `--all`, before a repo goes public. `--show` prints the matched text, for your own terminal |
| `is-public <url>` | Whether a remote counts as public, and how it knows |
| `install [--apply]` | Shows, then with `--apply` makes, the setup |
| `uninstall [--apply]` | Shows, then with `--apply` makes, the removal |
| `doctor [<folder>...]` | Checks git, the hook, its copy and gh; with folders, finds repos that switch the check off |
| `version` | Prints the version |

Before making a private repo public, run `scan <repo> --all`, fix what it finds, and push the
cleaned history to a new, empty public repo. Flipping a repo's visibility publishes its whole
history at once, and no hook runs for that.

## Files it reads and writes

It reads the settings file, the private terms file, the commits being pushed, and git's config.

In the doxblock folder it keeps a copy of the hook (`bin/`) and a saved list of your private repo
names (`private-repos.txt`), refreshed on each checked push. In git's global config it sets
`hook.doxblock.command` and `hook.doxblock.event`, only through `install --apply`, and
`uninstall --apply` removes them. It writes nothing in your repos.

## Network

Only GitHub, and only on a push to a GitHub remote or a `scan`:
- an anonymous `git ls-remote` of the remote's repo on github.com, to see whether it's public;
- with gh: the repo's visibility, your login, and the names of private repos owned by you, the
  remote's owner and any `accounts` you list, all with your own gh login.

No telemetry, and nothing else leaves the machine.

## Cost

The hook is a shell script: no model, no plan usage. Talking to the skill costs ordinary session
usage.

## Limits

- It catches what you've told it about, plus your home folder, your private repo names and AI
  attribution lines. A personal detail it doesn't know is just text.
- Plain terms match anywhere, even inside a longer word, so a short term can refuse ordinary
  text. Use full names, or a pattern with boundaries. Case is ignored for plain ASCII letters
  only, so list an accented name in each case you write it.
- A private repo name with a hyphen in it counts wherever it appears, so a generic one
  (`test-app`) can refuse ordinary text. List it under `Allowed names` to skip it.
- It sees only pushes from this machine. A visibility change, an edit on GitHub's website, pull
  request and issue text, a cloud agent's own push, release files and packages all bypass it.
- It doesn't read binary files' contents, or anything on hosts other than GitHub (GitHub
  Enterprise included).
- A generic account name (`runner`, `ubuntu`, `admin`) isn't treated as a home folder: it says
  nothing about you.
- It isn't a secret scanner. Use gitleaks or GitHub's secret scanning for keys and tokens.

## Security

[SECURITY.md](SECURITY.md) covers what this defends against, its controls, what they can't stop,
and how to report a problem.

## Development

    bash tests/run-all.sh

The suites run on Linux, macOS (its own bash 3.2) and Windows (Git Bash), and again on Windows from
a folder with a space and an apostrophe in its path. They build throwaway repos, git config files
and home folders in a temporary folder, and never touch your own git config.
`DOXBLOCK_NETWORK_TESTS=1` adds two checks against GitHub. [docs/DESIGN.md](docs/DESIGN.md)
explains why it's built this way.

## Licence

MIT. See [LICENSE](LICENSE).
