#!/usr/bin/env bash
# doxblock.sh: refuses a push to a public GitHub repo when a commit carries something you didn't
# mean to publish. Fixed patterns only: no model, no service of its own.
#
#   pre-push <remote-name> <remote-url>    the hook git runs, with git's ref lines on stdin
#   scan <repo> [<range>|--all] [--show]   check commits by hand, e.g. a whole history before it
#                                          goes public
#   is-public <url>                        exit 0 public, 1 private or not GitHub, 2 can't tell
#   install [--apply]                      copy the hook into the doxblock folder and show the two
#                                          git settings; --apply makes them
#   uninstall [--apply]                    show, or with --apply make, the settings' removal
#   doctor [<folder>...]                   check the install and the settings; repos under the
#                                          folders that switch it off
#   version
#
# It checks what a push would publish: every commit the public repo doesn't have yet (author,
# committer, message, the names of files added or renamed, every added line), the names of new
# branches and tags, and an annotated tag's tagger and message. Lines with NUL bytes (binary
# files) are skipped. Findings are printed as places, never the matched text, unless --show.
#
# Exit 0: nothing found, or the remote isn't public. Exit 1: findings (the push is refused).
# Exit 2: it couldn't do its job, which also refuses the push.
#
# For tests: DOXBLOCK_FORCE_PUBLIC=1 treats every remote as public, and DOXBLOCK_TEST_OFFLINE=1
# skips the anonymous and gh visibility checks; both can only make it stricter.
# DOXBLOCK_TEST_PRIVATE_NAMES (one per line) replaces the list from GitHub, and DOXBLOCK_GH names
# the gh command; the hook copy that install puts in place ignores both, and DOXBLOCK_HOME.
set -uo pipefail
export LC_ALL=C
# A replace ref would make git show one thing here while the push sends another.
export GIT_NO_REPLACE_OBJECTS=1

DOXBLOCK_VERSION=0.1.0
SELF_DIR=$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)
# shellcheck source=config.sh
. "$SELF_DIR/config.sh" || { printf 'doxblock: config.sh is missing beside %s\n' "$0" >&2; exit 2; }

ZERO=0000000000000000000000000000000000000000
TAB=$(printf '\t')
if [ "$DX_INSTALLED" = 1 ]; then GH=gh; else GH=${DOXBLOCK_GH:-gh}; fi
SHOW=0
WORK=""
COMMITS=""; TAGS=""; REFS=""

die() { printf 'doxblock: %s\n' "$*" >&2; exit 2; }
note() { printf 'doxblock: %s\n' "$*" >&2; }
cleanup() { [ -z "$WORK" ] || rm -rf "$WORK"; }
trap cleanup EXIT
gh_cmd() { GH_HOST=github.com "$GH" "$@"; }

# re_escape [slashes]: each line of stdin as a literal extended regex, escaping only what is
# special (newer GNU grep warns about a needless backslash). With "slashes", any run of / or \
# becomes "any run of / or \", so a path matches however it was written.
re_escape() {
  awk -v slashes="${1:-}" '{
    out = ""; n = length($0)
    for (i = 1; i <= n; i++) {
      c = substr($0, i, 1)
      if (slashes != "" && (c == "/" || c == "\\")) {
        out = out "[/\\\\]+"
        while (i < n && (substr($0, i + 1, 1) == "/" || substr($0, i + 1, 1) == "\\")) i++
      } else if (index(".[\\*^$+?(){|", c)) out = out "\\" c
      else out = out c
    }
    print out
  }'
}
escape_re() { printf '%s\n' "$1" | re_escape; }

# terms_to_regex <category> [comments]: plain terms on stdin -> "category<TAB>regex" lines. Blank
# lines and wrapping backticks are dropped; with "comments", so are lines that are "#" or start
# "# " (a term such as "#acme" stays).
terms_to_regex() {
  tr -d '\r' | sed "1s/^$(printf '\357\273\277')//" |
    awk -v comments="${2:-}" '{
      sub(/^[ \t]+/, ""); sub(/[ \t]+$/, "")
      if (comments != "" && ($0 == "#" || substr($0, 1, 2) == "# ")) next
      if (length($0) >= 2 && substr($0, 1, 1) == "`" && substr($0, length($0), 1) == "`") $0 = substr($0, 2, length($0) - 2)
      if ($0 != "") print
    }' |
    re_escape | awk -v T="$TAB" -v c="$1" '{ print c T $0 }'
}

# ---------------------------------------------------------------- is the remote public?

# remote_of <url> -> "github <owner/repo>", "gist <id>", "other", or "unknown <ssh host>" when an
# SSH host alias couldn't be resolved. Hosts match in any case, on any port; an SSH alias is
# followed to its real host name with ssh -G.
remote_of() {
  local u rest host path scheme owner repo real
  u=${1%/}
  case "$(lower "$u")" in *.git) u=${u%????} ;; esac
  case "$u" in
    [A-Za-z]:[/\\]*|/*|./*|../*|"") printf other; return ;;
    *://*)
      scheme=$(lower "${u%%://*}"); rest=${u#*://}; rest=${rest#*@}
      host=${rest%%/*}; path=${rest#*/}; [ "$path" != "$rest" ] || path=""
      host=${host%%:*}
      ;;
    *:*)
      scheme=ssh; rest=${u#*@}; host=${rest%%:*}; path=${rest#*:}
      ;;
    *) printf other; return ;;
  esac
  case "$scheme" in file) printf other; return ;; esac
  host=$(lower "$host"); path=${path#/}; path=${path#\~}
  case "$host" in
    github.com|www.github.com|ssh.github.com) ;;
    gist.github.com) ;;
    *)
      case "$scheme" in ssh|git+ssh|ssh+git) ;; *) printf other; return ;; esac
      real=$(ssh -G "$host" 2>/dev/null | awk '$1 == "hostname" { print $2; exit }')
      [ -n "$real" ] || { printf 'unknown %s' "$host"; return; }
      host=$(lower "$real")
      case "$host" in github.com|ssh.github.com|gist.github.com) ;; *) printf other; return ;; esac
      ;;
  esac
  if [ "$host" = gist.github.com ]; then
    printf 'gist %s' "${path##*/}"; return
  fi
  owner=${path%%/*}; repo=${path#*/}; repo=${repo%%/*}
  if [ -z "$owner" ] || [ -z "$repo" ] || [ "$repo" = "$path" ]; then printf other; return; fi
  printf 'github %s/%s' "$owner" "$repo"
}
slug_of() { local r; r=$(remote_of "$1"); case "$r" in github*) printf '%s' "${r#github }" ;; esac; }

# classify_anonymous <exit code> <git's error output> -> public, private or unknown.
# Only GitHub's two answers for a repo nobody may read anonymously count as private; anything
# else (no network, a proxy, a time-out, a 403) is unknown.
classify_anonymous() {
  [ "$1" = 0 ] && { printf public; return; }
  case "$(lower "$2")" in
    *"repository not found"*|*"could not read username"*|*"terminal prompts disabled"*|*"authentication failed"*) printf private ;;
    *) printf unknown ;;
  esac
}

# anonymous_visibility <owner/repo>: ask GitHub as nobody. It runs in an empty folder with an empty
# home, without the user's or the system's git config (no URL rewrites, credentials, .netrc or
# extra headers) and with prompts off, so nothing of the user's can change the answer.
anonymous_visibility() {
  local err rc empty
  empty=$(mktemp -d "${TMPDIR:-/tmp}/doxblock-anon.XXXXXX") || { printf unknown; return; }
  err=$(cd "$empty" && env -u GIT_CONFIG_PARAMETERS -u GIT_CONFIG_COUNT -u GIT_DIR -u GIT_WORK_TREE \
      -u GIT_INDEX_FILE -u GIT_ASKPASS -u SSH_ASKPASS \
      HOME="$empty" XDG_CONFIG_HOME="$empty" GIT_CONFIG_GLOBAL=/dev/null GIT_CONFIG_NOSYSTEM=1 \
      GIT_TERMINAL_PROMPT=0 GCM_INTERACTIVE=never \
      git -c credential.helper= -c http.lowSpeedLimit=1 -c http.lowSpeedTime=15 \
        ls-remote --heads "https://github.com/$1.git" 2>&1 >/dev/null)
  rc=$?
  rm -rf "$empty"
  classify_anonymous "$rc" "$err"
}

in_public_repos_setting() {  # <owner/repo>
  local want item
  want=$(lower "$1")
  while IFS= read -r item; do
    item=$(lower "$(unbacktick "$item")")
    item=${item%/}; item=${item%.git}
    case "$item" in *github.com/*) item=${item##*github.com/} ;; esac
    [ "$item" = "$want" ] && return 0
  done < <(cfg_list "public repos")
  return 1
}

# visibility <url> -> "public <slug> <how>", "private <slug> <how>", "other", or
# "unknown <slug or host> <why>".
visibility() {
  local r slug v
  r=$(remote_of "$1")
  case "$r" in
    other)
      if [ "${DOXBLOCK_FORCE_PUBLIC:-}" = 1 ]; then
        v=$(basename "${1%/}"); printf 'public local/%s test-switch' "${v%.git}"; return
      fi
      printf other; return ;;
    unknown*) printf 'unknown %s ssh-host' "${r#unknown }"; return ;;
    gist*) printf 'public gist/%s gist' "${r#gist }"; return ;;
  esac
  slug=${r#github }
  if [ "${DOXBLOCK_FORCE_PUBLIC:-}" = 1 ]; then printf 'public %s test-switch' "$slug"; return; fi
  if [ "${DOXBLOCK_TEST_OFFLINE:-}" != 1 ]; then
    v=$(anonymous_visibility "$slug")
    case "$v" in public|private) printf '%s %s anonymous' "$v" "$slug"; return ;; esac
    if v=$(gh_cmd api "repos/$slug" --jq .visibility 2>/dev/null) && [ -n "$v" ]; then
      case "$v" in
        public) printf 'public %s gh' "$slug"; return ;;
        private|internal) printf 'private %s gh' "$slug"; return ;;
      esac
    fi
  fi
  if in_public_repos_setting "$slug"; then printf 'public %s setting' "$slug"; return; fi
  printf 'unknown %s github' "$slug"
}

# ---------------------------------------------------------------- what counts as a finding

# github_login: the gh login, saved for when gh can't be reached. Empty when unknown.
github_login() {
  local me f="$DX_HOME/github-login.txt"
  me=$(gh_cmd api user --jq .login 2>/dev/null) || me=""
  if [ -n "$me" ]; then mkdir -p "$DX_HOME" && printf '%s\n' "$me" > "$f"; printf '%s' "$me"; return; fi
  [ -f "$f" ] && head -n 1 "$f" | tr -d '\r\n'
}

# private_names <owner of the remote> <login> -> one private or internal repo name per line, or
# exit 2. Refreshed from GitHub on every checked push; the saved copy is used for up to a week
# when GitHub can't be reached.
private_names() {
  if [ "$DX_INSTALLED" = 0 ] && [ -n "${DOXBLOCK_TEST_PRIVATE_NAMES+x}" ]; then printf '%s\n' "$DOXBLOCK_TEST_PRIVATE_NAMES"; return 0; fi
  [ "$(on_off "$(cfg "private names")" on)" = on ] || return 0
  local owners owner names all="" ok=1 failed="" cache="$DX_HOME/private-repos.txt"
  [ -n "$2" ] || { ok=0; failed="your own account (gh login unknown)"; }
  owners=$(printf '%s\n%s\n' "$2" "$1"; cfg_list accounts | sed 's/^`\(.*\)`$/\1/')
  owners=$(printf '%s\n' "$owners" | tr -d '\r' | sed '/^$/d' | sort -fu)
  while IFS= read -r owner; do
    [ -n "$owner" ] || continue
    if names=$(gh_cmd repo list "$owner" --limit 20000 --json name,visibility \
        --jq '.[] | select(.visibility != "PUBLIC") | .name' 2>/dev/null); then
      all+="$names"$'\n'
    else
      ok=0; failed="${failed:+$failed, }$owner"
    fi
  done <<<"$owners"
  if [ "$ok" = 1 ]; then
    mkdir -p "$DX_HOME" && printf '%s' "$all" | sed '/^$/d' | sort -u > "$cache"
    cat "$cache"
    return 0
  fi
  if [ -f "$cache" ] && [ -z "$(find "$cache" -mtime +7 2>/dev/null)" ]; then
    note "couldn't list the private repo names of $failed from GitHub (is gh installed and signed in?), so the copy saved in the last week is used."
    cat "$cache"
    return 0
  fi
  die "couldn't list the private repo names of $failed from GitHub, and there's no copy saved in the last week, so the push is refused rather than half-checked. Install the GitHub CLI and run 'gh auth login', fix the account name under accounts, or set 'private names: off' in the settings."
}

# check_regex <where> <regex>: exit 2 when it isn't a usable extended regex.
check_regex() {
  printf 'x\n' | grep -E -e "$2" >/dev/null 2>&1
  [ $? = 2 ] && die "a pattern under $1 in the settings isn't a valid extended regular expression."
  printf '\n' | grep -q -E -e "$2" 2>/dev/null && die "a pattern under $1 in the settings matches an empty line, so it would flag everything."
  return 0
}

# patterns_from <section>: "label<TAB>regex" for each "- label: `regex`" (or "- `regex`") item.
patterns_from() {
  local item label re
  while IFS= read -r item; do
    case "$item" in *\`*\`*) ;; *) continue ;; esac   # cfg_problems has refused the push already
    label=${item%%\`*}; re=${item#*\`}; re=${re%\`*}
    label=$(printf '%s' "$label" | sed 's/[[:space:]]*:[[:space:]]*$//; s/^[[:space:]]*//')
    [ -n "$re" ] || continue
    [ -n "$label" ] || label="your pattern"
    check_regex "$1" "$re"
    printf '%s\t%s\n' "$label" "$re"
  done < <(cfg_list "$1")
}

# path_forms <path>: one regex per way the path can be written in text (Windows, Git Bash, WSL,
# Cygwin, Unix, ~), each matched as a path only.
path_forms() {
  local p rest drive sep='[/\\]+' end='([^a-z0-9_-]|$)' start='(^|[^a-z0-9_.~-])'
  p=$(printf '%s' "$(expand_home "$1")" | tr '\\' '/')
  case "$1" in "~/"*) p="~/${1#\~/}" ;; esac
  p=${p%/}
  [ -n "$p" ] || return 0
  case "$p" in
    "~/"*)
      rest=${p#\~/}
      printf '%s\n' "~$sep$(printf '%s\n' "$rest" | re_escape slashes)$end"
      path_forms "$HOME/$rest"
      ;;
    [A-Za-z]:|[A-Za-z]:/*)
      drive=$(lower "${p%%:*}"); rest=${p#?:}; rest=${rest#/}
      [ -z "$rest" ] || rest=$(printf '%s\n' "$rest" | re_escape slashes)
      if [ -z "$rest" ]; then
        printf '%s\n' "(^|[^a-z0-9])$drive:[/\\\\]"
      else
        printf '%s\n' "$drive:$sep$rest$end"
        printf '%s\n' "$start/$drive/$rest$end"
        printf '%s\n' "/(mnt|cygdrive)/$drive/$rest$end"
      fi
      ;;
    /[A-Za-z])
      path_forms "${p:1:1}:" ;;
    /[A-Za-z]/*)
      # A Git Bash path: also its Windows form, which prints the Git Bash and Unix forms too.
      path_forms "${p:1:1}:/${p#/?/}" ;;
    /*)
      printf '%s\n' "$start$(printf '%s\n' "$p" | re_escape slashes)$end"
      ;;
  esac
}

# home_forms: the user's own home folder, in every OS's spelling. Any "home" or "users" folder
# followed by the user's name counts (/home, /Users, C:\Users, /var/home, Cygwin, WSL shares),
# as does Windows' short form of a long name (JANESM~1) and the home folder's own full path. A
# generic account name (root, admin, ubuntu...) says nothing about anyone, so it's left out.
home_forms() {
  local name esc short end='([^a-z0-9_-]|$)'
  name=$(basename "$(canon "$HOME")")
  case "$(lower "$name")" in
    ''|/|.|..|root|admin|administrator|user|users|default|public|home|ubuntu|runner|vagrant|ec2-user|pi|guest) return 0 ;;
  esac
  esc=$(escape_re "$name")
  printf '%s\n' "[/\\\\]+(home|users)[/\\\\]+$esc$end"
  short=$(printf '%s' "$name" | tr -cd 'A-Za-z0-9' | cut -c1-6)
  if [ -n "$short" ] && { [ "${#name}" -gt 8 ] || [ "$short" != "$name" ]; }; then
    printf '%s\n' "[/\\\\]+users[/\\\\]+$short~[0-9]+"
  fi
  # The full path, as $HOME has it and with links resolved (macOS's /var is /private/var).
  path_forms "$(printf '%s' "$HOME" | tr '\\' '/')"
  [ "$(canon "$HOME")" = "$HOME" ] || path_forms "$(canon "$HOME")"
}

# build_terms <owner/repo>: fills $WORK/terms.all (everywhere) and $WORK/terms.msg (messages
# only), one "category<TAB>regex" per line.
build_terms() {
  local owner=${1%%/*} repo names owners_re item f ld me problems
  repo=$(lower "${1##*/}")
  : > "$WORK/terms.all"; : > "$WORK/terms.msg"

  problems=$(cfg_problems)
  if [ -n "$problems" ]; then
    printf '%s\n' "$problems" | sed 's/^/  settings /' >&2
    die "the settings file has mistakes (above) that would switch checks off, so the push is refused until they're fixed. doctor lists them too."
  fi

  home_forms | awk -v T="$TAB" '{ print "home folder path" T $0 }' >> "$WORK/terms.all" ||
    die "couldn't build the home folder patterns"
  while IFS= read -r item; do
    path_forms "$(unbacktick "$item")" | awk -v T="$TAB" '{ print "machine path" T $0 }' >> "$WORK/terms.all" ||
      die "couldn't build the path patterns"
  done < <(cfg_list paths)

  cfg_list "personal terms" | terms_to_regex 'personal term' >> "$WORK/terms.all" ||
    die "couldn't build the personal term patterns"

  f=$(cfg "private terms"); f=$(expand_home "${f:-$DX_HOME/private-terms.txt}")
  if [ -f "$f" ]; then
    if [ "$(tr -d '\000' < "$f" | wc -c)" != "$(wc -c < "$f")" ]; then
      die "the private terms file looks like UTF-16 (it has NUL bytes), so none of its terms would match. Save it as UTF-8."
    fi
    terms_to_regex 'private term' comments < "$f" >> "$WORK/terms.all" ||
      die "couldn't build the private term patterns"
  elif [ -n "$(cfg "private terms")" ]; then
    die "the private terms file named in the settings doesn't exist, so the push is refused rather than checked without it."
  fi

  me=""
  if [ "$DX_INSTALLED" = 1 ] || [ -z "${DOXBLOCK_TEST_PRIVATE_NAMES+x}" ]; then
    [ "$(on_off "$(cfg "private names")" on)" = off ] || me=$(github_login)
  fi
  names=$(private_names "$owner" "$me") || exit 2
  if [ -n "$names" ]; then
    # GitHub owner names are letters, digits and hyphens, so they need no escaping.
    owners_re=$(printf '%s\n%s\n' "$owner" "$me"; cfg_list accounts | sed 's/^`\(.*\)`$/\1/')
    owners_re=$(printf '%s\n' "$owners_re" | tr -d '\r' | sed '/^$/d' | sort -fu | tr '\n' '|'); owners_re=${owners_re%|}
    cfg_list "allowed names" | sed 's/^`\(.*\)`$/\1/' | tr '[:upper:]' '[:lower:]' > "$WORK/allowed"
    # A name with a hyphen, underscore or dot counts wherever it appears; a plain word, or a
    # name starting with a dot (.github), only as owner/name, or ordinary text would trip it.
    # The public repo's own name and the allowed names never count.
    printf '%s\n' "$names" | tr -d '\r' | sed '/^$/d' |
      awk -v repo="$repo" 'FILENAME == ARGV[1] { ok[$0] = 1; next } { l = tolower($0); if (l != repo && !(l in ok)) print }' "$WORK/allowed" - |
      re_escape | awk -v T="$TAB" -v owners="$owners_re" '{
          if (substr($0, 1, 2) != "\\." && ($0 ~ /[-_]/ || index($0, "\\."))) print "private repo name" T "(^|[^a-z0-9_.-])" $0 "([^a-z0-9_-]|$)"
          else print "private repo name" T "(" owners ")/" $0 "([^a-z0-9_-]|$)"
        }' >> "$WORK/terms.all" || die "couldn't build the private repo name patterns"
  fi

  patterns_from patterns >> "$WORK/terms.all" || exit 2
  patterns_from "message patterns" >> "$WORK/terms.msg" || exit 2

  if [ "$(on_off "$(cfg attribution)" on)" = on ]; then
    local ai='(claude|anthropic|openai|chatgpt|codex|copilot|gemini|cursor|devin|aider|windsurf|codeium|tabnine|codewhisperer|amazon q)'
    {
      printf 'AI attribution\tco-authored-by:.*(^|[^a-z0-9])%s([^a-z0-9]|$)\n' "$ai"
      printf 'AI attribution\tnoreply@anthropic\\.com\n'
      printf 'AI attribution\t[0-9]+\\+copilot@users\\.noreply\\.github\\.com\n'
      printf 'AI attribution\tgenerated (with|by) .{0,20}(^|[^a-z0-9])%s([^a-z0-9]|$)\n' "$ai"
    } >> "$WORK/terms.msg"
  fi

  ld=$(on_off "$(cfg "last-drinks notes")" auto)
  if [ "$ld" = auto ]; then
    if [ -f "${LAST_DRINKS_HOME:-$HOME/.last-drinks}/config.md" ]; then ld=on; else ld=off; fi
  fi
  [ "$ld" = on ] && printf 'session note line\t^(wip|branch|state|next):\n' >> "$WORK/terms.msg"
  return 0
}

# ---------------------------------------------------------------- reading the commits

# The options that make git's output the same whatever the user's or the repo's config says:
# merges shown against each parent, no prefixes changed, no external or text-converted diffs,
# every file shown as text (a repo's attributes can't hide one), no signatures, no colour.
LOG_OPTS='--no-walk=unsorted --stdin --root --diff-merges=separate --no-color --no-ext-diff --no-textconv --no-relative --no-show-signature'

# extract <repo-dir>: $COMMITS, $TAGS and $REFS -> $WAY/lines, one per thing to check:
# kind<TAB>sha<TAB>file<TAB>line<TAB>text. Kinds: author, committer, tagger (names), message,
# tagmessage, added, path, ref.
extract() {
  local dir=$1
  : > "$WORK/lines"
  if [ -n "$COMMITS" ]; then
    # shellcheck disable=SC2086
    printf '%s\n' "$COMMITS" | git -C "$dir" -c core.quotePath=false log $LOG_OPTS \
        -p --text -U0 --inter-hunk-context=0 --src-prefix=a/ --dst-prefix=b/ \
        --format='%x01C %h%n%x01A %an%n%x01K %cn%n%x01M%n%B%n%x01D' \
      | tr '\000' '\002' | awk -v T="$TAB" '
          function unq(p) { if (p ~ /^".*"$/) p = substr(p, 2, length(p) - 2); sub(/^b\//, "", p); return p }
          /^\001C / { sha = substr($0, 4); section = ""; next }
          /^\001A / { print "author" T sha T "" T "" T substr($0, 4); next }
          /^\001K / { print "committer" T sha T "" T "" T substr($0, 4); next }
          /^\001M/  { section = "message"; mline = 0; next }
          /^\001D/  { section = "diff"; header = 0; next }
          section == "message" {
            mline++
            t = $0; sub(/\r$/, "", t)
            if (t != "") print "message" T sha T "" T mline T t
            next
          }
          section != "diff" { next }
          /^diff --git / { header = 1; file = ""; next }
          header && /^\+\+\+ / { p = substr($0, 5); file = (p == "/dev/null") ? "" : unq(p); next }
          header && /^--- / { next }
          /^@@ / {
            header = 0
            if (match($0, /\+[0-9]+/)) n = substr($0, RSTART + 1, RLENGTH - 1) + 0
            next
          }
          header { next }
          /^ / { n++; next }
          /^\+/ {
            t = substr($0, 2); sub(/\r$/, "", t)
            ln = n; n++
            if (t == "" || index(t, "\002")) next    # empty, or the bytes of a binary file
            # A lockfile integrity line is nothing but a random hash (npm "integrity": "sha512-..",
            # yarn integrity sha512-..). A short term can match inside one by chance, so a line
            # that is only that is not checked. Anything else on the line and it is checked whole.
            if (t ~ /^[ \t]*"?integrity"?:?[ \t]+"?sha(1|256|384|512)-[A-Za-z0-9+\/]+=*"?,?[ \t]*$/) next
            print "added" T sha T file T ln T t
          }
        ' > "$WORK/lines" || return 2
    # The names of files added, copied or renamed, binary files included. A deleted or changed
    # file's name was already there, and refusing it would stop the cleanup of a leaked name.
    # shellcheck disable=SC2086
    printf '%s\n' "$COMMITS" | git -C "$dir" -c core.quotePath=false log $LOG_OPTS \
        --name-only --diff-filter=ACR --format='%x01C %h' \
      | awk -v T="$TAB" '
          /^\001C / { sha = substr($0, 4); next }
          $0 != "" { p = $0; if (p ~ /^".*"$/) p = substr(p, 2, length(p) - 2); print "path" T sha T p T "" T p }
        ' >> "$WORK/lines" || return 2
  fi
  local t
  for t in $TAGS; do
    git -C "$dir" cat-file tag "$t" 2>/dev/null | awk -v T="$TAB" -v sha="$(git -C "$dir" rev-parse --short "$t")" '
      body == 0 && /^tagger / { s = substr($0, 8); sub(/ <.*/, "", s); print "tagger" T sha T "" T "" T s; next }
      body == 0 && /^$/ { body = 1; next }
      body == 0 { next }
      /^-----BEGIN (PGP|SSH) SIGNATURE-----/ { sig = 1 }
      sig { next }
      { mline++; t = $0; sub(/\r$/, "", t); if (t != "") print "tagmessage" T sha T "" T mline T t }
    ' >> "$WORK/lines"
  done
  # New branch and tag names: "branch<TAB>name" lines.
  printf '%s' "$REFS" | awk -F "$TAB" -v T="$TAB" '$2 != "" { print "ref" T "-" T $1 T "" T $2 }' >> "$WORK/lines"
  sort -u -o "$WORK/lines" "$WORK/lines"
}

# identity_findings <repo-dir>: author, committer and tagger emails that aren't public identities,
# or that belong to an AI tool while attribution is on.
identity_findings() {
  local dir=$1 allowed item sha who email ok a t ai=""
  allowed=$(cfg_list "public identities" | while IFS= read -r item; do lower "$(unbacktick "$item")"; echo; done | tr -d '\r' | sed '/^$/d')
  [ -n "$allowed" ] || allowed=$'*@users.noreply.github.com\nnoreply@github.com'
  [ "$(on_off "$(cfg attribution)" on)" = on ] && ai=1
  {
    [ -z "$COMMITS" ] || printf '%s\n' "$COMMITS" | git -C "$dir" log --no-walk=unsorted --stdin --format='%h author %ae%n%h committer %ce'
    for t in $TAGS; do
      printf '%s tagger %s\n' "$(git -C "$dir" rev-parse --short "$t")" \
        "$(git -C "$dir" cat-file tag "$t" 2>/dev/null | sed -n '/^$/q; s/^tagger .*<\(.*\)>.*/\1/p')"
    done
  } | while read -r sha who email; do
    [ -n "$sha" ] || continue
    email=$(lower "${email:-}")
    if [ -n "$ai" ] && printf '%s\n' "$email" | grep -q -E '(^|[^a-z0-9])(copilot|claude|chatgpt|codex|devin)[^@]*@users\.noreply\.github\.com$|@(anthropic|openai)\.com$'; then
      if [ "$SHOW" = 1 ]; then printf '  %s %s: the email belongs to an AI tool: %s\n' "$sha" "$who" "$email"
      else printf '  %s %s: the email belongs to an AI tool\n' "$sha" "$who"; fi
      continue
    fi
    ok=0
    while IFS= read -r a; do
      case "$a" in
        '*@'*) case "$email" in *"${a#\*}") [ -n "${email%"${a#\*}"}" ] && ok=1 ;; esac ;;
        *) [ "$email" = "$a" ] && ok=1 ;;
      esac
    done <<<"$allowed"
    [ "$ok" = 1 ] && continue
    if [ "$SHOW" = 1 ]; then
      printf '  %s %s: the email is not one of your public identities: %s\n' "$sha" "$who" "${email:-(none)}"
    else
      printf '  %s %s: the email is not one of your public identities\n' "$sha" "$who"
    fi
  done
}

# text_findings: $WORK/lines against the terms -> finding lines on stdout.
text_findings() {
  local set file cat n
  cut -f5- "$WORK/lines" > "$WORK/text"
  awk -F "$TAB" 'NR == FNR { k[FNR] = $1; next } { if (k[FNR] == "message" || k[FNR] == "tagmessage") print; else print "" }' \
    "$WORK/lines" "$WORK/text" > "$WORK/msgtext"
  : > "$WORK/hits"
  for set in all msg; do
    # One pattern file per category, so each hit can be labelled.
    rm -f "$WORK/cat.$set".*
    # The folder goes in through the environment: awk -v would read a backslash in it as an
    # escape (C:\a becomes C:<bell>), and the patterns would go nowhere.
    DX_BASE="$WORK/cat.$set" awk -F "$TAB" '
      BEGIN { base = ENVIRON["DX_BASE"] }
      $2 != "" {
        if (!($1 in idx)) { idx[$1] = ++n; print $1 > (base ".names") }
        print $2 > (base "." idx[$1])
      }' "$WORK/terms.$set" || die "the scan couldn't run (the patterns couldn't be sorted by kind)"
    if [ ! -f "$WORK/cat.$set.names" ]; then
      [ -s "$WORK/terms.$set" ] && die "the scan couldn't run (the patterns went missing)"
      continue
    fi
    file=text; [ "$set" = msg ] && file=msgtext
    n=0
    while IFS= read -r cat; do
      n=$((n + 1))
      grep -n -a -i -E -f "$WORK/cat.$set.$n" "$WORK/$file" > "$WORK/grep.out"
      case $? in 0|1) ;; *) die "the scan couldn't run (grep failed on the $cat patterns)" ;; esac
      DX_CAT="$cat" awk -F: -v T="$TAB" '{ print $1 T ENVIRON["DX_CAT"] }' "$WORK/grep.out" >> "$WORK/hits" ||
        die "the scan couldn't run (labelling the $cat hits failed)"
    done < "$WORK/cat.$set.names"
  done
  [ -s "$WORK/hits" ] || return 0
  sort -u -o "$WORK/hits" "$WORK/hits"
  # A file whose name matches anything is never named in a place: its lines print as
  # "(a flagged file name)", whether the name was flagged in this push or was public already.
  awk -F "$TAB" 'NR == FNR { hit[$1] = 1; next } (FNR in hit) && $1 == "added" { print $3 }' "$WORK/hits" "$WORK/lines" |
    sort -u > "$WORK/hit.files"
  cut -f2- "$WORK/terms.all" | sed '/^$/d' > "$WORK/all.re"
  : > "$WORK/flagged.files"
  if [ -s "$WORK/hit.files" ] && [ -s "$WORK/all.re" ]; then
    grep -a -i -E -f "$WORK/all.re" "$WORK/hit.files" > "$WORK/flagged.files"
    case $? in 0|1) ;; *) die "the scan couldn't run (grep failed on the file names)" ;; esac
  fi
  # Print each place once, with every category that hit it.
  awk -F "$TAB" -v T="$TAB" -v show="$SHOW" '
    FILENAME == ARGV[1] { masked[$0] = 1; next }
    FILENAME == ARGV[2] { c[$1] = ($1 in c) ? c[$1] ", " $2 : $2; next }
    (FNR in c) {
      k = $1
      t = $0; for (j = 0; j < 4; j++) t = substr(t, index(t, T) + 1)
      if (k == "author" || k == "committer" || k == "tagger") where = $2 " " k " name"
      else if (k == "message") where = $2 " message line " $4
      else if (k == "tagmessage") where = $2 " tag message line " $4
      else if (k == "path") where = $2 " a file name in this commit"
      else if (k == "ref") where = "the new " $3 " name in this push"
      else if ($3 in masked) where = $2 " (a flagged file name):" $4
      else where = $2 " " $3 ":" $4
      line = "  " where ": " c[FNR]
      if (show == 1) line = line ": " substr(t, 1, 200)
      print line
    }' "$WORK/flagged.files" "$WORK/hits" "$WORK/lines" || die "the scan couldn't run (printing the findings failed)"
}

# check_commits <repo-dir> <owner/repo>: $COMMITS, $TAGS and $REFS. Prints the findings, returns
# 1 when there are any.
check_commits() {
  local dir=$1 slug=$2 n total
  COMMITS=$(printf '%s\n' "$COMMITS" | sed '/^$/d' | sort -u)
  if [ -z "$COMMITS" ] && [ -z "$TAGS" ] && [ -z "$REFS" ]; then
    note "nothing new for the public repo $slug."
    return 0
  fi
  n=$(printf '%s\n' "$COMMITS" | sed '/^$/d' | wc -l | tr -d ' ')
  WORK=$(mktemp -d "${TMPDIR:-/tmp}/doxblock.XXXXXX") || die "couldn't make a temporary folder"
  # On Windows, one spelling (C:/x) for the folder; on Unix a backslash is part of a name.
  [ "$DX_WIN" = 1 ] && WORK=$(canon "$WORK")
  build_terms "$slug"
  extract "$dir" || die "couldn't read the commits"
  {
    identity_findings "$dir"
    text_findings
  } > "$WORK/findings" || exit 2
  total=$(wc -l < "$WORK/findings" | tr -d ' ')
  if [ "$total" != 0 ]; then
    head -n 60 "$WORK/findings"
    [ "$total" -le 60 ] || printf '  ...and %s more\n' "$((total - 60))"
    printf '\ndoxblock: REFUSED. %s finding(s) in what this push would publish to the public repo %s (%s new commit(s)).\n' "$total" "$slug" "$n" >&2
    printf 'Fix the commits that carry them: every commit in the push is published, so a later commit that removes something is not enough. Amend the last commit, or rewrite the older ones, before pushing again. A branch or tag name needs a new name.\n' >&2
    if [ "$SHOW" != 1 ]; then
      printf 'To see the matched text, run this in your own terminal: %s scan . origin/main..HEAD --show (with the range you pushed)\n' "$(sh_quote "$(canon "$SELF_DIR")/doxblock.sh")" >&2
    fi
    printf 'An agent should fix the commits, or stop and ask. Only the user decides to publish something this refuses.\n' >&2
    return 1
  fi
  note "$n new commit(s) for the public repo $slug checked, nothing found."
  return 0
}

# ---------------------------------------------------------------- choosing what a push publishes

# public_excludes <remote-name> <remote-url> -> "^sha" per line: what's already public. Every
# branch and tag the remote has (asked live, and as last fetched), and the remote-tracking
# branches of any other remote that's a public GitHub repo, such as the upstream of a fork.
public_excludes() {
  local name=$1 url=$2 r rurl
  {
    git ls-remote --heads --tags "$url" 2>/dev/null | cut -f1
    if git remote 2>/dev/null | grep -qxF -- "$name"; then
      git for-each-ref --format='%(objectname)' "refs/remotes/$name/" 2>/dev/null
    fi
    for r in $(git remote 2>/dev/null); do
      [ "$r" != "$name" ] || continue
      rurl=$(git remote get-url "$r" 2>/dev/null) || continue
      case "$(visibility "$rurl")" in
        public*) git for-each-ref --format='%(objectname)' "refs/remotes/$r/" 2>/dev/null ;;
      esac
    done
  } | sed '/^$/d' | sort -u | git cat-file --batch-check='%(objectname) %(objecttype)' 2>/dev/null |
    awk '$2 == "commit" || $2 == "tag" { print "^" $1 }'
}

cmd_pre_push() {  # <remote-name> <remote-url>, ref lines on stdin
  local name=$1 url=$2 vis slug lref lsha rref rsha peeled kind want="" excludes
  vis=$(visibility "$url")
  case "$vis" in
    other|private*) cat >/dev/null; return 0 ;;
    unknown*ssh-host)
      cat >/dev/null
      vis=${vis#unknown }
      die "couldn't tell where the SSH host ${vis%% *} leads (ssh -G gave no host name), so the push is refused rather than left unchecked."
      ;;
    unknown*)
      cat >/dev/null
      vis=${vis#unknown }
      die "couldn't tell whether ${vis%% *} is public (GitHub didn't answer an anonymous check, and gh couldn't say), so the push is refused. Check your connection, sign in with 'gh auth login', or list the repo under public repos in the settings if it is public."
      ;;
  esac
  slug=${vis#public }; slug=${slug%% *}
  COMMITS=""; TAGS=""; REFS=""
  while read -r lref lsha rref rsha; do
    [ -n "${lsha:-}" ] || continue
    [ "$lsha" = "$ZERO" ] && continue
    kind=$(git cat-file -t "$lsha" 2>/dev/null) || die "couldn't read $lsha, which this push sends"
    peeled=$(git cat-file -t "$lsha^{}" 2>/dev/null)
    if [ "$peeled" = blob ] || [ "$peeled" = tree ]; then
      die "$rref points at a file or a folder, not a commit. doxblock doesn't read those, so the push is refused."
    fi
    [ "$kind" = tag ] && TAGS="$TAGS $lsha"
    want="$want$lsha"$'\n'
    if [ "$rsha" = "$ZERO" ]; then
      case "$rref" in
        refs/heads/*) REFS="${REFS}branch$TAB${rref#refs/heads/}"$'\n' ;;
        refs/tags/*) REFS="${REFS}tag$TAB${rref#refs/tags/}"$'\n' ;;
        *) REFS="${REFS}ref$TAB$rref"$'\n' ;;
      esac
    fi
  done
  if [ -n "$want" ]; then
    excludes=$(public_excludes "$name" "$url")
    COMMITS=$(printf '%s%s\n' "$want" "$excludes" | sed '/^$/d' | git rev-list --stdin) ||
      die "couldn't work out which commits this push would publish, so it's refused."
  fi
  check_commits . "$slug"
}

cmd_scan() {  # <repo-dir> [<range>|--all] [--show]
  local dir="" range="" a url slug me
  for a in "$@"; do
    case "$a" in
      --show) SHOW=1 ;;
      *) if [ -z "$dir" ]; then dir=$a; elif [ -z "$range" ]; then range=$a; else die "scan takes a folder, a range and --show"; fi ;;
    esac
  done
  [ -n "$dir" ] || die "scan needs a repo folder"
  git -C "$dir" rev-parse --git-dir >/dev/null 2>&1 || die "$dir is not a git repo"
  url=$(git -C "$dir" config --get remote.origin.url 2>/dev/null || true)
  slug=$(slug_of "$url")
  if [ -z "$slug" ]; then
    me=$(gh_cmd api user --jq .login 2>/dev/null || true)
    slug="${me:-local}/$(basename "$(cd "$dir" && pwd)")"
  fi
  TAGS=""; REFS=""
  if [ "$range" = --all ]; then
    COMMITS=$(git -C "$dir" rev-list --all) || die "couldn't list the commits"
    TAGS=$(git -C "$dir" for-each-ref refs/tags --format='%(objecttype) %(objectname)' | sed -n 's/^tag //p')
    REFS=$(git -C "$dir" for-each-ref refs/heads refs/tags --format='%(refname)' |
      sed "s#^refs/heads/#branch$TAB#; s#^refs/tags/#tag$TAB#")$'\n'
  else
    COMMITS=$(git -C "$dir" rev-list "${range:-HEAD}") || die "couldn't list the commits in ${range:-HEAD}"
  fi
  check_commits "$dir" "$slug"
}

cmd_is_public() {  # <url>
  local vis
  vis=$(visibility "$1")
  case "$vis" in
    public*) printf 'public (%s)\n' "${vis##* }"; return 0 ;;
    private*) printf 'not public (%s)\n' "${vis##* }"; return 1 ;;
    other) printf 'not a GitHub repo: not checked\n'; return 1 ;;
    *ssh-host) printf "can't tell: the SSH host doesn't resolve\n"; return 2 ;;
    *) printf "can't tell\n"; return 2 ;;
  esac
}

cmd_install() {  # [--apply]
  local apply=0 bin cmd state="new" old=""
  [ "${1:-}" = --apply ] && apply=1
  [ "$DX_INSTALLED" = 0 ] || die "run install from the plugin's copy, not the installed one"
  bin="$DX_HOME/bin"
  cmd=$(hook_command)
  if [ -f "$bin/doxblock.sh" ]; then
    if cmp -s "$SELF_DIR/doxblock.sh" "$bin/doxblock.sh" && cmp -s "$SELF_DIR/config.sh" "$bin/config.sh" && [ -f "$bin/installed-home" ]; then
      state=current
    else
      state=replace
      old=$(sed -n 's/^DOXBLOCK_VERSION=//p' "$bin/doxblock.sh" | head -n 1)
    fi
  fi
  if [ "$apply" = 0 ]; then
    printf 'This would:\n'
    case "$state" in
      new) printf '  copy the hook to %s\n' "$(canon "$DX_HOME")/bin" ;;
      replace) printf '  replace the hook copy in %s (doxblock %s) with doxblock %s\n' "$(canon "$DX_HOME")/bin" "${old:-unknown}" "$DOXBLOCK_VERSION" ;;
      current) printf '  keep the hook copy in %s (already doxblock %s)\n' "$(canon "$DX_HOME")/bin" "$DOXBLOCK_VERSION" ;;
    esac
    printf '  run: git config --global --replace-all hook.doxblock.command %s\n' "$(sh_quote "$cmd")"
    printf '  run: git config --global --replace-all hook.doxblock.event pre-push\n'
    git_at_least 2 54 || printf 'But git is %s, and doxblock needs 2.54 or later: update git first.\n' "$(git_version)"
    printf 'Nothing changed. Run install --apply to do it.\n'
    return 0
  fi
  git_at_least 2 54 || die "git is $(git_version); doxblock needs git 2.54 or later, which runs hooks set in git's config. Update git first."
  mkdir -p "$bin" || die "couldn't make $bin"
  if [ "$state" != current ]; then
    cp "$SELF_DIR/doxblock.sh" "$bin/doxblock.sh.new" && cp "$SELF_DIR/config.sh" "$bin/config.sh" &&
      : > "$bin/installed-home" && mv -f "$bin/doxblock.sh.new" "$bin/doxblock.sh" && chmod +x "$bin/doxblock.sh" ||
      die "couldn't copy the hook into $bin"
  fi
  git config --global --replace-all hook.doxblock.command "$cmd" || die "couldn't set hook.doxblock.command"
  git config --global --replace-all hook.doxblock.event pre-push || die "couldn't set hook.doxblock.event"
  [ "$(git config --global --get hook.doxblock.command)" = "$cmd" ] || die "git's config doesn't read back the hook command as written"
  printf 'Installed: git runs %s before every push, from every repo on this machine.\n' "$(hook_script)"
}

cmd_uninstall() {  # [--apply]
  if [ "${1:-}" != --apply ]; then
    printf 'This would run:\n  git config --global --unset-all hook.doxblock.command\n  git config --global --unset-all hook.doxblock.event\n'
    printf 'and leave %s (your settings) in place. Nothing changed. Run uninstall --apply to do it.\n' "$(canon "$DX_HOME")"
    return 0
  fi
  git config --global --unset-all hook.doxblock.command 2>/dev/null
  git config --global --unset-all hook.doxblock.event 2>/dev/null
  if git config --global --get hook.doxblock.command >/dev/null 2>&1; then die "the hook is still in git's global config"; fi
  printf 'Removed: pushes are no longer checked. Your settings in %s are untouched.\n' "$(canon "$DX_HOME")"
}

# switched_off <repo folder, or "" for the global config>: the hook settings there that stop the
# check. A repo's own hook.doxblock.command or .event replaces the install's.
switched_off() {
  local v v2
  if [ -n "$1" ]; then
    git -C "$1" config --local --get-all hook.doxblock.command >/dev/null 2>&1 &&
      printf 'sets hook.doxblock.command, which replaces the hook\n'
    git -C "$1" config --local --get-all hook.doxblock.event >/dev/null 2>&1 &&
      printf 'sets hook.doxblock.event, which can stop it running on pushes\n'
  fi
  for v in hook.doxblock.enabled hook.pre-push.enabled; do
    if [ -n "$1" ]; then v2=$(git -C "$1" config --local --get "$v" 2>/dev/null); else v2=$(cd / && git config --get "$v" 2>/dev/null); fi
    case "$(lower "${v2:-}")" in
      false|no|off|0) printf 'sets %s = false, which switches the check off\n' "$v" ;;
    esac
  done
}

cmd_doctor() {  # [<folder>...]
  local problems=0 cmd want ev f repo top line
  ok() { printf 'ok       %s\n' "$*"; }
  bad() { printf 'PROBLEM  %s\n' "$*"; problems=$((problems + 1)); }
  if git_at_least 2 54; then ok "git $(git_version)"; else bad "git $(git_version) is older than 2.54, which doxblock needs"; fi
  cmd=$(cd / && git config --get hook.doxblock.command 2>/dev/null || true)
  want=$(hook_command)
  if [ -z "$cmd" ]; then
    bad "the hook isn't in git's global config: run install --apply"
  elif [ "$cmd" != "$want" ]; then
    bad "the hook command in git's config isn't the one install writes ($want): run install --apply"
  else
    ok "hook.doxblock.command is set, quoted"
  fi
  ev=$(cd / && git config --get-all hook.doxblock.event 2>/dev/null || true)
  case "$ev" in *pre-push*) ok "it runs on pre-push" ;; *) bad "hook.doxblock.event doesn't include pre-push: run install --apply" ;; esac
  if [ ! -f "$(hook_script)" ]; then
    bad "the hook copy $(hook_script) is missing: run install --apply"
  elif [ "$DX_INSTALLED" = 0 ]; then
    if cmp -s "$SELF_DIR/doxblock.sh" "$(hook_script)" && cmp -s "$SELF_DIR/config.sh" "$(dirname "$(hook_script)")/config.sh"; then
      ok "the hook copy is current"
    else
      bad "the hook copy differs from this version of doxblock: run install, then install --apply"
    fi
  fi
  while IFS= read -r line; do [ -n "$line" ] && bad "git's config $line"; done < <(switched_off "")
  while IFS= read -r line; do [ -n "$line" ] && bad "settings $line"; done < <(cfg_problems)
  if [ "$(on_off "$(cfg "private names")" on)" = on ]; then
    if ! command -v "$GH" >/dev/null 2>&1; then
      bad "private names is on but the GitHub CLI isn't installed: install it and run 'gh auth login', or set 'private names: off'"
    elif gh_cmd auth status >/dev/null 2>&1; then
      ok "gh is signed in"
    else
      bad "gh isn't signed in: run 'gh auth login'"
    fi
    f="$DX_HOME/private-repos.txt"
    if [ -f "$f" ]; then
      if [ -n "$(find "$f" -mtime +7 2>/dev/null)" ]; then
        bad "the saved list of private repo names is more than a week old, so it isn't used: a push refreshes it once gh works"
      else
        ok "the saved list of private repo names is less than a week old (refreshed on every checked push)"
      fi
    fi
  else
    ok "private names: off"
  fi
  [ -f "$DX_CONFIG" ] && ok "settings: $(canon "$DX_CONFIG")" || printf 'note     no settings file yet (%s): the defaults apply\n' "$(canon "$DX_CONFIG")"
  for f in "$@"; do
    [ -d "$f" ] || { bad "$f is not a folder"; continue; }
    while IFS= read -r repo; do
      top=$(dirname "$repo")
      while IFS= read -r line; do [ -n "$line" ] && bad "$(canon "$top") $line"; done < <(git -C "$top" rev-parse --git-dir >/dev/null 2>&1 && switched_off "$top")
    done < <(find "$f" -maxdepth 3 -name .git 2>/dev/null)
  done
  if [ "$problems" = 0 ]; then printf '\nAll good.\n'; return 0; fi
  printf '\n%s problem(s).\n' "$problems"
  return 1
}

main() {
  case "${1:-}" in
    pre-push)  [ $# -eq 3 ] || die "pre-push needs <remote-name> <remote-url>"; cmd_pre_push "$2" "$3" ;;
    scan)      shift; cmd_scan "$@" ;;
    is-public) [ $# -eq 2 ] || die "is-public needs <url>"; cmd_is_public "$2" ;;
    install)   shift; cmd_install "$@" ;;
    uninstall) shift; cmd_uninstall "$@" ;;
    doctor)    shift; cmd_doctor "$@" ;;
    version)   printf 'doxblock %s\n' "$DOXBLOCK_VERSION" ;;
    *)         sed -n '2,27p' "${BASH_SOURCE[0]}" | sed 's/^# \{0,1\}//'; exit 2 ;;
  esac
}

if [ "${BASH_SOURCE[0]}" = "$0" ]; then main "$@"; fi
