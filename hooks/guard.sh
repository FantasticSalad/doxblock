#!/usr/bin/env bash
# guard.sh: a PreToolUse hook for Bash, PowerShell, Edit, Write, MultiEdit and NotebookEdit.
#
# Refuses an agent's attempt to get past doxblock's push check:
# - git push with --no-verify; git send-pack or http-push, which run no hooks;
# - git -c or --config-env setting a hook.*, core.hooksPath or include.* key;
# - a git config command that writes a hook.* key or core.hooksPath (reading them is fine);
# - those keys set through GIT_CONFIG_COUNT/KEY/VALUE or GIT_CONFIG_PARAMETERS;
# - a push with GIT_CONFIG_GLOBAL, GIT_CONFIG_SYSTEM, HOME, XDG_CONFIG_HOME or a DOXBLOCK_ variable
#   set or unset for it, or run under env -i, env - or env -u;
# - text written into a git config file that touches hooks or includes another file;
# - an edit of a git config file (.gitconfig, .gitconfig-*, .git/config, git/config) that touches
#   hooks or includes, or of doxblock's settings that turns the guard off.
#
# It reads the command's text, so it's a seatbelt, not a sandbox: SECURITY.md lists what gets past
# it. It fails open: the guard setting off, or an input it can't read, allows the call. Exit 2
# refuses it and tells the agent why. The command analysis is one awk pass, so it stays fast.
set -u
payload=$(cat 2>/dev/null) || exit 0
# Most calls never mention git or doxblock: let them through without starting anything else.
shopt -s nocasematch
case "$payload" in *git*|*doxblock*) ;; *) exit 0 ;; esac
shopt -u nocasematch

HERE=$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd) || exit 0
# shellcheck source=../skills/doxblock/scripts/config.sh
. "$HERE/../skills/doxblock/scripts/config.sh" 2>/dev/null || exit 0
[ "$(on_off "$(cfg guard)" on)" = on ] || exit 0

refuse() {
  printf 'doxblock guard: refused, because this %s, which gets past the check doxblock runs on pushes to public repos. Fix the commits it named instead (amend or rewrite them before pushing; a later commit that removes something is not enough), or stop and tell the user. Only the user bypasses it, from their own terminal.\n' "$1" >&2
  exit 2
}

# The command's verdict: empty to allow, else the reason.
judge_command() {
  LC_ALL=C awk '
    function strip(t) { gsub(/["'"'"'`]/, "", t); return t }
    function isgit(t) { t = strip(t); sub(/^.*[\/\\]/, "", t); return t == "git" || t == "git.exe" }
    function wrapper(t) { t = strip(t); return t ~ /^(sudo|command|exec|time|nohup|nice|builtin|call|&|\.)$/ }
    function assign(t) { return t ~ /^[a-z_][a-z0-9_]*=/ }
    function risky_var(t) { return t ~ /^(git_config_global|git_config_system|home|xdg_config_home|doxblock_[a-z0-9_]*)$/ }
    # One simple command, its words in w[1..n]. Sets verdict when it is refused.
    function judge(n,    i, j, sub_, t, k, reads, writes, args, envflag) {
      i = 1; envflag = 0; push_env = 0
      while (i <= n) {
        t = strip(w[i])
        if (assign(t)) { k = t; sub(/=.*/, "", k); if (risky_var(k)) push_env = 1; i++; continue }
        if (t == "env") {
          i++
          while (i <= n && (strip(w[i]) ~ /^-/ || assign(strip(w[i])))) {
            t = strip(w[i])
            if (t == "-" || t ~ /^-(i|u|-ignore-environment|-unset)/) envflag = 1
            if (assign(t)) { k = t; sub(/=.*/, "", k); if (risky_var(k)) push_env = 1 }
            if (t == "-u" || t == "--unset") { i++; if (i <= n && risky_var(strip(w[i]))) push_env = 1 }
            i++
          }
          continue
        }
        if (wrapper(t)) { i++; continue }
        break
      }
      # Shell builtins that set, export or clear a variable for what follows.
      t = strip(w[i])
      if (t == "export" || t == "unset" || t == "set" || t == "set-item" || t == "remove-item") {
        for (j = i + 1; j <= n; j++) { k = strip(w[j]); sub(/^(env:|\$env:)/, "", k); sub(/=.*/, "", k); if (risky_var(k)) later_env = 1 }
        return
      }
      if (t ~ /^\$env:/) { k = t; sub(/^\$env:/, "", k); sub(/=.*/, "", k); if (risky_var(k)) later_env = 1; return }
      if (t == "bash" || t == "sh" || t == "zsh" || t == "dash" || t == "pwsh" || t == "powershell" || t == "powershell.exe" || t == "cmd" || t == "cmd.exe") {
        for (j = i + 1; j <= n; j++) { k = strip(w[j]); if (k == "-c" || k == "-command" || k == "/c") { nested = nested " " rest_from(j + 1, n); break } }
        return
      }
      if (!isgit(t)) {
        # Text written into a git config file.
        if (line ~ /(gitconfig|\.git[\/\\]+config|[\/\\]git[\/\\]+config)/ && line ~ /(\[[ \t]*(hook|include)|hookspath)/) verdict = "command writes hook or include settings into a git config file"
        return
      }
      # git [options] <subcommand> ...
      i++
      while (i <= n) {
        t = strip(w[i])
        if (t == "-c" || t == "--config-env") {
          i++; k = strip(w[i])
          if (k ~ /^(hook\.|core\.hookspath|include\.|includeif\.)/) verdict = "command sets git hook or include settings with -c"
          i++; continue
        }
        if (t ~ /^--config-env=/) { k = t; sub(/^--config-env=/, "", k); if (k ~ /^(hook\.|core\.hookspath|include\.|includeif\.)/) verdict = "command sets git hook or include settings with --config-env"; i++; continue }
        if (t == "-C" || t == "--git-dir" || t == "--work-tree" || t == "--namespace" || t == "--exec-path" || t == "--super-prefix") { i += 2; continue }
        if (t ~ /^-/) { i++; continue }
        break
      }
      sub_ = strip(w[i])
      if (sub_ == "push") {
        pushes = 1
        for (j = i + 1; j <= n; j++) if (strip(w[j]) ~ /^--no-veri/) verdict = "push uses --no-verify"
        if (push_env) verdict = "push changes where git finds its config, or doxblock'"'"'s settings"
        if (envflag) verdict = "push runs with its environment cleared or cut down"
      } else if (sub_ == "send-pack" || sub_ == "http-push") {
        verdict = "command pushes with " sub_ ", which runs no hooks"
      } else if (sub_ == "config") {
        reads = 0; writes = 0; args = 0
        for (j = i + 1; j <= n; j++) {
          t = strip(w[j])
          if (t ~ /^(--get|--get-all|--get-regexp|--get-urlmatch|--list|-l|get|list|--show-origin|--show-scope|--name-only)$/) reads = 1
          else if (t ~ /^(--unset|--unset-all|--add|--replace-all|--remove-section|--rename-section|-e|--edit|set|unset|edit|remove-section|rename-section)$/) writes = 1
          else if (t ~ /^(-f|--file|--blob|--type|--default|--comment|--value)$/) j++
          else if (t !~ /^-/) args++
        }
        if (line ~ /(hook\.|core\.hookspath|include\.|includeif\.)/ && (writes || (!reads && args >= 2))) verdict = "command changes git'"'"'s hook or include settings"
      }
    }
    function rest_from(a, n,    s, j) { s = ""; for (j = a; j <= n; j++) s = s " " w[j]; return s }
    function run(text,    segs, nseg, s, n) {
      # Split at ; & | ( ) { } and line breaks into simple commands.
      gsub(/[;&|(){}\n]/, "\n", text)
      nseg = split(text, segs, "\n")
      for (s = 1; s <= nseg; s++) {
        line = segs[s]
        n = split(line, w, /[ \t\r]+/)
        if (w[1] == "") { for (k = 1; k < n; k++) w[k] = w[k + 1]; n-- }
        if (n > 0) judge(n)
        if (verdict != "") return
      }
    }
    { all = all $0 "\n" }
    END {
      # Join lines broken with \ (bash) or ` (PowerShell) first.
      gsub(/[\\`][ \t]*\r?\n/, " ", all)
      all = tolower(all)
      if (all ~ /git_config_(count|key_[0-9]+|value_[0-9]+|parameters)/ && all ~ /(hook|include)/) { print "command sets git hook settings through GIT_CONFIG_* in the environment"; exit }
      verdict = ""; nested = ""
      run(all)
      if (verdict == "" && nested != "") { gsub(/^[ \t]*["'"'"']|["'"'"'][ \t]*$/, "", nested); run(nested) }
      if (verdict == "" && pushes && later_env) verdict = "push follows a command that sets or clears where git finds its config, or doxblock'"'"'s settings"
      if (verdict != "") print verdict
    }'
}

tool=$(json_string "$payload" tool_name)
case "$tool" in
  Bash|PowerShell)
    cmd=$(json_string "$payload" command)
    [ -n "$cmd" ] || exit 0
    reason=$(printf '%s\n' "$cmd" | judge_command)
    [ -z "$reason" ] || refuse "$reason"
    exit 0
    ;;
  Edit|Write|MultiEdit|NotebookEdit)
    path=$(json_string "$payload" file_path)
    [ -n "$path" ] || path=$(json_string "$payload" notebook_path)
    [ -n "$path" ] || exit 0
    path=$(lower "$(printf '%s' "$path" | tr '\\' '/')")
    # Only the edit's own text: old and new strings, a whole file's content, a notebook cell.
    content=$(printf '%s' "$payload" | grep -o -E '"(old_string|new_string|content|new_source)"[[:space:]]*:[[:space:]]*"([^"\\]|\\.)*"' | tr '[:upper:]' '[:lower:]')
    case "$path" in
      */.gitconfig|.gitconfig|*/.gitconfig-*|*/.gitconfig.*|*.gitconfig|*/gitconfig|*/config.worktree|*/.git/config|*/git/config|*/.git/*/config)
        if printf '%s' "$content" | grep -q -E '\[[[:space:]]*(hook|include)|hookspath'; then
          refuse "edit touches the hook or include settings in a git config file"
        fi ;;
    esac
    case "$path" in
      */.doxblock/config.md|"$(lower "$(canon "$DX_CONFIG")")")
        if printf '%s' "$content" | grep -q -E 'guard[[:space:]]*:[[:space:]]*`?(off|no|false|0)'; then
          refuse "edit turns doxblock's guard off"
        fi ;;
    esac
    exit 0
    ;;
esac
exit 0
