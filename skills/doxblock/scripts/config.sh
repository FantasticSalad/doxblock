# config.sh: settings and paths, shared by doxblock.sh and the plugin's hooks. Sourced, never run.
#
# Settings live in a markdown file, ~/.doxblock/config.md (DOXBLOCK_HOME moves the folder). It is
# read as text with awk; nothing in it is sourced or run. settings.md beside SKILL.md has the
# format.
#
# The hook copy that install puts in <doxblock folder>/bin carries a marker file, installed-home.
# That copy reads the settings from the folder it was installed into, whatever DOXBLOCK_HOME says
# in the environment of a later push.

_dx_dir=$(cd "$(dirname "${BASH_SOURCE[0]}")" 2>/dev/null && pwd)
if [ -n "$_dx_dir" ] && [ -f "$_dx_dir/installed-home" ]; then
  DX_INSTALLED=1
  DX_HOME=$(cd "$_dx_dir/.." && pwd)
else
  DX_INSTALLED=0
  DX_HOME="${DOXBLOCK_HOME:-$HOME/.doxblock}"
fi
DX_CONFIG="$DX_HOME/config.md"

case "$(uname -s 2>/dev/null)" in
  MINGW*|MSYS*|CYGWIN*) DX_WIN=1 ;;
  *) DX_WIN=0 ;;
esac

# The headings the settings file may use, and the keys under "## Settings".
DX_SECTIONS='settings|public identities|personal terms|paths|patterns|message patterns|accounts|public repos|allowed names|notes'
DX_KEYS='private names|attribution|last-drinks notes|guard|private terms'

# The awk preamble every reader shares: a byte-order mark is dropped, fence lines are skipped
# (their contents still count), and a heading loses a trailing colon.
_DX_AWK='
  function trim(s) { sub(/^[ \t]+/, "", s); sub(/[ \t\r]+$/, "", s); return s }
  function heading(s) { s = tolower(trim(substr(s, 4))); sub(/[ \t]*:$/, "", s); gsub(/[ \t]+/, " ", s); return s }
  NR == 1 { sub(/^\357\273\277/, "") }
  /^[ \t]*```/ { next }
'

# cfg <key>: the first "- key: value" line's value under "## Settings". Keys match in lower case,
# with runs of spaces as one. A value wrapped in backticks loses them.
cfg() {
  [ -f "$DX_CONFIG" ] || return 0
  LC_ALL=C awk -v want_key="$1" "$_DX_AWK"'
    /^## / { sec = heading($0); next }
    /^#/ { next }
    sec == "settings" {
      line = $0
      if (line !~ /^[ \t]*[-*][ \t]+/) next
      sub(/^[ \t]*[-*][ \t]+/, "", line)
      i = index(line, ":")
      if (i < 2) next
      k = tolower(trim(substr(line, 1, i - 1)))
      gsub(/[ \t]+/, " ", k)
      if (k != want_key) next
      v = trim(substr(line, i + 1))
      if (length(v) >= 2 && substr(v, 1, 1) == "`" && substr(v, length(v), 1) == "`") v = substr(v, 2, length(v) - 2)
      print v
      exit
    }' "$DX_CONFIG"
}

# cfg_list <section>: every "- item" line under "## <section>" (matched in lower case), trimmed.
cfg_list() {
  [ -f "$DX_CONFIG" ] || return 0
  LC_ALL=C awk -v want="$1" "$_DX_AWK"'
    /^## / { sec = heading($0); next }
    /^#/ { next }
    sec == want && /^[ \t]*[-*][ \t]+/ {
      line = $0
      sub(/^[ \t]*[-*][ \t]+/, "", line)
      line = trim(line)
      if (line != "") print line
    }' "$DX_CONFIG"
}

# cfg_problems: one "line N: what" per mistake in the settings file that would otherwise switch a
# check off without a word. A push is refused while there are any; doctor lists them.
cfg_problems() {
  [ -f "$DX_CONFIG" ] || return 0
  LC_ALL=C awk -v sections="$DX_SECTIONS" -v keys="$DX_KEYS" "$_DX_AWK"'
    BEGIN { n = split(sections, s, "|"); for (i = 1; i <= n; i++) known[s[i]] = 1
            n = split(keys, k, "|"); for (i = 1; i <= n; i++) key[k[i]] = 1 }
    /^## / {
      sec = heading($0)
      if (!(sec in known)) printf "line %d: \"%s\" is not a section doxblock knows, so nothing under it is read\n", NR, trim($0)
      next
    }
    /^# / || /^#$/ || /^#[^#]/ { next }
    /^###/ { printf "line %d: a ### heading is not read; sections are ## headings\n", NR; next }
    trim($0) == "" { next }
    sec == "notes" { next }
    !/^[ \t]*[-*][ \t]+/ {
      if (sec == "") printf "line %d: text before the first ## heading is not read\n", NR
      else printf "line %d: not a \"- \" item, so it is not read\n", NR
      next
    }
    {
      item = $0; sub(/^[ \t]*[-*][ \t]+/, "", item); item = trim(item)
      if (sec == "settings") {
        i = index(item, ":")
        kk = (i > 1) ? tolower(trim(substr(item, 1, i - 1))) : ""
        gsub(/[ \t]+/, " ", kk)
        v = tolower(trim(substr(item, i + 1))); gsub(/`/, "", v)
        if (!(kk in key)) printf "line %d: \"%s\" is not a setting doxblock knows\n", NR, (kk == "" ? item : kk)
        else if (kk != "private terms" && v !~ /^(on|off|yes|no|true|false|auto)$/) printf "line %d: %s should be on or off\n", NR, kk
        else if (kk == "last-drinks notes" && v == "") printf "line %d: %s needs a value\n", NR, kk
      } else if (sec == "patterns" || sec == "message patterns") {
        if (item !~ /`.+`/) printf "line %d: a pattern goes in backticks: - label: `regex`\n", NR
      } else if (sec == "paths") {
        p = item; gsub(/`/, "", p)
        if (p !~ /^(\/|~\/|~$|\$HOME([\/\\]|$)|\$\{HOME\}([\/\\]|$)|[A-Za-z]:([\/\\]|$))/) printf "line %d: a path starts with /, ~/, $HOME or a drive letter, so this one is not read\n", NR
      }
    }' "$DX_CONFIG"
}

lower() { printf '%s' "$1" | tr '[:upper:]' '[:lower:]'; }

# unbacktick <text>: the text without one pair of wrapping backticks.
unbacktick() {
  case "$1" in
    \`*\`) local v="${1#\`}"; printf '%s' "${v%\`}" ;;
    *) printf '%s' "$1" ;;
  esac
}

expand_home() {
  case "$1" in
    "~") printf '%s' "$HOME" ;;
    "~/"*) printf '%s/%s' "$HOME" "${1#\~/}" ;;
    '$HOME') printf '%s' "$HOME" ;;
    '$HOME/'*|'$HOME\'*) printf '%s/%s' "$HOME" "${1#\$HOME?}" ;;
    '${HOME}') printf '%s' "$HOME" ;;
    '${HOME}/'*|'${HOME}\'*) printf '%s/%s' "$HOME" "${1#\$\{HOME\}?}" ;;
    *) printf '%s' "$1" ;;
  esac
}

# canon <path>: one spelling of a path. An existing folder is resolved through links (pwd -P).
# On Windows the result is C:/x/y, which bash, git and git's hook shell all accept, even with a
# space or an apostrophe in it.
canon() {
  local p="$1" d
  [ -n "$p" ] || return 0
  p=$(printf '%s' "$p" | tr '\\' '/')
  if [ -d "$p" ]; then d=$(cd "$p" 2>/dev/null && pwd -P) && p="$d"; fi
  if [ "$DX_WIN" = 1 ] && command -v cygpath >/dev/null 2>&1; then p=$(cygpath -m "$p"); fi
  while [ "${#p}" -gt 1 ] && [ "${p%/}" != "$p" ]; do
    case "$p" in ?:/) break ;; esac
    p="${p%/}"
  done
  printf '%s' "$p"
}

# on_off <value> <default>: "on" or "off".
on_off() {
  case "$(lower "$1")" in
    on|yes|true|1) printf on ;;
    off|no|false|0) printf off ;;
    *) printf '%s' "$2" ;;
  esac
}

# git_at_least <major> <minor>: true when git is that version or newer.
git_at_least() {
  local v maj min
  v=$(git --version 2>/dev/null | sed -n 's/^git version \([0-9][0-9]*\)\.\([0-9][0-9]*\).*/\1 \2/p')
  [ -n "$v" ] || return 1
  maj=${v% *}; min=${v#* }
  [ "$maj" -gt "$1" ] || { [ "$maj" -eq "$1" ] && [ "$min" -ge "$2" ]; }
}
git_version() { git --version 2>/dev/null | sed -n 's/^git version //p'; }

# sh_quote <text>: the text in single quotes for a POSIX shell, so git's hook shell reads a path
# with a space, an apostrophe or a dollar sign as one word.
sh_quote() { printf "'%s'" "$(printf '%s' "$1" | sed "s/'/'\\\\''/g")"; }

# The hook as git calls it: the copy in the doxblock folder, quoted, with the pre-push command.
hook_script() { printf '%s/bin/doxblock.sh' "$(canon "$DX_HOME")"; }
hook_command() { printf '%s pre-push' "$(sh_quote "$(hook_script)")"; }

# json_string <json> <key>: the first "key": "string" value in a hook's input, unescaped. Empty
# when absent. A key inside another string can't match, because JSON escapes that string's quotes.
json_string() {
  printf '%s' "$1" | grep -o -E "\"$2\"[[:space:]]*:[[:space:]]*\"([^\"\\\\]|\\\\.)*\"" | head -n 1 |
    sed -E 's/^"[^"]*"[[:space:]]*:[[:space:]]*"//; s/"$//' |
    awk '{
      out = ""; n = length($0)
      for (i = 1; i <= n; i++) {
        c = substr($0, i, 1)
        if (c == "\\" && i < n) {
          i++; c = substr($0, i, 1)
          if (c == "n") c = "\n"; else if (c == "t") c = "\t"; else if (c == "r") c = "\r"; else if (c == "u") c = "\\u"
        }
        out = out c
      }
      printf "%s", out
    }'
}
