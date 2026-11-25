#!/usr/bin/env bash
# Link pi and Claude Code config from this repo into $HOME and register
# Claude Code MCP servers, marketplaces and plugins.
#
# Usage: setup.sh [pi|claude|all] [--check]
# Exit: 0 success / clean check, 1 error, 2 --check found problems.
set -euo pipefail

REPO="$(dirname "$(readlink -f "${BASH_SOURCE[0]}")")"

BILI_PACKAGE="billion-context@0.1.216"
AGENTMEMORY_PACKAGE="myagentmemory@0.6.1"
MARKETPLACES=(
  "claude-plugins-official|anthropics/claude-plugins-official"
  "ponytail|DietrichGebert/ponytail"
  "dotfiles|$REPO/claude"
)
PLUGINS=(
  superpowers@claude-plugins-official
  ponytail@ponytail
  chrome-devtools-mcp@claude-plugins-official
  gopls-lsp@claude-plugins-official
  typescript-lsp@claude-plugins-official
  pyright-lsp@claude-plugins-official
  jdtls-lsp@claude-plugins-official
  csharp-lsp@claude-plugins-official
  php-lsp@claude-plugins-official
  html-lsp@dotfiles
  tsubus-agent-skills@dotfiles
)

part=all
check=0
for arg in "$@"; do
  case "$arg" in
    pi | claude | all) part="$arg" ;;
    --check) check=1 ;;
    *) echo "usage: setup.sh [pi|claude|all] [--check]" >&2; exit 1 ;;
  esac
done

case ":$PATH:" in
  *":$HOME/.local/bin:"*) ;;
  *) echo "PATH: $HOME/.local/bin is not on your login PATH; add it so bili and agent-memory are found" ;;
esac
PATH="$HOME/.local/bin:$PATH"

do_pi=0
do_claude=0
[[ $part == pi || $part == all ]] && do_pi=1
[[ $part == claude || $part == all ]] && do_claude=1

changed=0
ok=0
problems=0

die() {
  echo "setup.sh: $*" >&2
  exit 1
}

# --- prerequisites (before any change) ---------------------------------------

required=(jq readlink)
((do_claude)) && required+=(claude npm git)
for tool in "${required[@]}"; do
  command -v "$tool" >/dev/null 2>&1 || die "required tool not found: $tool"
done

# --- links ---------------------------------------------------------------------

# Prints ok | missing | wrong | dangling | plain for DEST relative to SRC.
link_state() {
  local src="$1" dest="$2"
  if [[ -L $dest ]]; then
    if [[ "$(readlink -f "$dest")" == "$(readlink -f "$src")" ]]; then
      echo ok
    elif [[ ! -e $dest ]]; then
      echo dangling
    else
      echo wrong
    fi
  elif [[ -e $dest ]]; then
    echo plain
  else
    echo missing
  fi
}

show_diff() {
  local src="$1" dest="$2"
  if [[ -f $dest ]]; then
    diff -u "$src" "$dest" || true
  else
    echo "$dest: is a directory, not diffed"
  fi
}

# Echoes the first unused DEST.bak-<timestamp>[-N] path.
backup_path() {
  local dest="$1" stamp base candidate n=1
  stamp="$(date +%Y%m%d-%H%M%S)"
  base="$dest.bak-$stamp"
  candidate="$base"
  while [[ -e $candidate || -L $candidate ]]; do
    n=$((n + 1))
    candidate="$base-$((n - 1))"
  done
  echo "$candidate"
}

# Moves DEST to DEST.bak-<timestamp>[-N]; echoes the backup path.
backup() {
  local dest="$1" candidate
  candidate="$(backup_path "$dest")"
  mv -n "$dest" "$candidate"
  if [[ -e $dest || -L $dest || ! ( -e $candidate || -L $candidate ) ]]; then
    die "$dest: could not move to $candidate"
  fi
  echo "$candidate"
}

make_link() {
  local src="$1" dest="$2"
  mkdir -p "$(dirname "$dest")"
  ln -sfn "$src" "$dest"
}

link_apply() {
  local src="$1" dest="$2" state bak
  state="$(link_state "$src" "$dest")"
  case "$state" in
    ok)
      ok=$((ok + 1))
      echo "$dest: ok"
      ;;
    missing)
      make_link "$src" "$dest"
      changed=$((changed + 1))
      echo "$dest: linked to $src"
      ;;
    wrong | dangling)
      make_link "$src" "$dest"
      changed=$((changed + 1))
      echo "$dest: replaced $state link, now linked to $src"
      ;;
    plain)
      echo "$dest: is not a link; differences from repo (see --check to adopt them instead):"
      show_diff "$src" "$dest"
      bak="$(backup "$dest")"
      make_link "$src" "$dest"
      changed=$((changed + 1))
      echo "$dest: moved to $bak, linked to $src"
      ;;
  esac
}

# Copies file DEST over SRC and verifies it; fails (leaving DEST alone) otherwise.
copy_into_repo() {
  local src="$1" dest="$2"
  cp -f -- "$dest" "$src" || {
    echo "$dest: not adopted: copy to $src failed"
    return 1
  }
  cmp -s -- "$dest" "$src" || {
    echo "$dest: not adopted: copy mismatch"
    return 1
  }
}

adopt() {
  local src="$1" dest="$2" status
  status="$(git -C "$REPO" status --porcelain -- "$src" 2>/dev/null)" || {
    echo "$dest: not adopted: cannot check $src with git"
    return 1
  }
  if [[ -n $status ]]; then
    echo "$dest: not adopted: $src has uncommitted changes in the repo"
    return 1
  fi
  copy_into_repo "$src" "$dest" || return 1
  make_link "$src" "$dest"
  echo "$dest: adopted into $src and relinked"
}

restore() {
  local src="$1" dest="$2" bak
  bak="$(backup "$dest")"
  make_link "$src" "$dest"
  echo "$dest: moved to $bak, relinked to $src"
}

link_check() {
  local src="$1" dest="$2" state answer=s resolved=0
  state="$(link_state "$src" "$dest")"
  case "$state" in
    ok)
      ok=$((ok + 1))
      echo "$dest: ok"
      return
      ;;
    missing) echo "$dest: missing (should link to $src)" ;;
    wrong) echo "$dest: wrong target $(readlink "$dest") (should be $src)" ;;
    dangling) echo "$dest: dangling link (should be $src)" ;;
    plain)
      echo "$dest: replaced by plain file or directory; differences from repo:"
      show_diff "$src" "$dest"
      read -r -p "[a]dopt into repo / [r]estore link / [s]kip: " answer || answer=s
      case "$answer" in
        a)
          if [[ -f $dest ]]; then
            adopt "$src" "$dest" && resolved=1
          else
            echo "$dest: not adopted: a directory cannot be adopted"
          fi
          ;;
        r)
          restore "$src" "$dest"
          resolved=1
          ;;
        *) echo "$dest: skipped" ;;
      esac
      ;;
  esac
  if ((resolved)); then
    ok=$((ok + 1))
  else
    problems=$((problems + 1))
  fi
}

link() {
  if ((check)); then link_check "$@"; else link_apply "$@"; fi
}

link_pi() {
  local f
  for f in AGENTS.md claude-bridge.json context-roll.json mcp.json model-aliases.json pi-vcc-config.json settings.json; do
    link "$REPO/pi/$f" "$HOME/.pi/agent/$f"
  done
  link "$REPO/pi/web-search.json" "$HOME/.pi/web-search.json"
  if [[ -L $HOME/.pi/agent/agents && ! -e $HOME/.pi/agent/agents ]]; then
    echo "$HOME/.pi/agent/agents: warning: dangling link (known leftover), left alone"
  fi
}

link_claude() {
  link "$REPO/claude/settings.json" "$HOME/.claude/settings.json"
  link "$REPO/claude/agents" "$HOME/.claude/agents"
  link "$REPO/pi/AGENTS.md" "$HOME/.claude/CLAUDE.md"
  link "$REPO/claude/bili.json" "${XDG_CONFIG_HOME:-$HOME/.config}/billion-context/billion-context.json"
}

# --- claude extras -------------------------------------------------------------

claude_settings="$HOME/.claude/settings.json"
claude_json="$HOME/.claude.json"

bili_ready() {
  [[ -f $claude_settings && -f $claude_json ]] || return 1
  jq -e '.env.ANTHROPIC_BASE_URL' "$claude_settings" >/dev/null 2>&1 \
    && jq -e '.mcpServers.bili' "$claude_json" >/dev/null 2>&1
}

# mcp.json with leading "~/" in string values expanded to $HOME/.
expanded_mcp() {
  jq -c --arg home "$HOME" \
    'walk(if type == "string" and startswith("~/") then $home + "/" + .[2:] else . end)' \
    "$REPO/claude/mcp.json"
}

# Prints the registered config of server NAME (empty if none).
current_mcp() {
  [[ -f $claude_json ]] || return 0
  jq -c --arg n "$1" '.mcpServers[$n] // empty' "$claude_json"
}

# Succeeds if CURRENT holds every key of DESIRED with the same value.
mcp_matches() {
  jq -n -e --argjson d "$1" --argjson c "$2" \
    '($c | with_entries(select(.key as $k | $d | has($k)))) == $d' >/dev/null
}

extra_ok() {
  ok=$((ok + 1))
  echo "$1: ok"
}

extra_problem() {
  problems=$((problems + 1))
  echo "$1: $2"
}

extra_done() {
  changed=$((changed + 1))
  echo "$1: $2"
}

claude_extras() {
  local name desired current mcp_all marketplace_list plugin_json plugin_list plugin_enabled entry id source

  if bili_ready; then
    extra_ok "bili"
  elif ((check)); then
    extra_problem "bili" "not set up (run setup.sh claude)"
  else
    bili plugin install claude </dev/null
    extra_done "bili" "installed claude integration"
  fi

  mcp_all="$(expanded_mcp)"
  while IFS= read -r name; do
    desired="$(jq -c --arg n "$name" '.[$n]' <<<"$mcp_all")"
    current="$(current_mcp "$name")"
    if [[ -z $current ]]; then
      if ((check)); then
        extra_problem "mcp $name" "not registered"
      else
        claude mcp add-json --scope user "$name" "$desired" </dev/null
        extra_done "mcp $name" "registered"
      fi
    elif mcp_matches "$desired" "$current"; then
      extra_ok "mcp $name"
    elif ((check)); then
      extra_problem "mcp $name" "registered config differs from claude/mcp.json"
    else
      claude mcp remove --scope user "$name" </dev/null
      claude mcp add-json --scope user "$name" "$desired" </dev/null
      extra_done "mcp $name" "re-registered with changed config"
    fi
  done < <(jq -r 'keys[]' "$REPO/claude/mcp.json")

  marketplace_list="$(claude plugin marketplace list --json </dev/null)"
  for entry in "${MARKETPLACES[@]}"; do
    name="${entry%%|*}"
    source="${entry#*|}"
    if jq -e --arg n "$name" 'any(.[]; .name == $n)' <<<"$marketplace_list" >/dev/null; then
      extra_ok "marketplace $name"
    elif ((check)); then
      extra_problem "marketplace $name" "not added"
    else
      claude plugin marketplace add "$source" </dev/null
      extra_done "marketplace $name" "added from $source"
    fi
  done

  plugin_json="$(claude plugin list --json </dev/null)"
  plugin_list="$(jq -r '.[].id' <<<"$plugin_json")"
  plugin_enabled="$(jq -r '.[] | select(.enabled) | .id' <<<"$plugin_json")"
  for id in "${PLUGINS[@]}"; do
    if grep -Fxq -- "$id" <<<"$plugin_enabled"; then
      extra_ok "plugin $id"
    elif grep -Fxq -- "$id" <<<"$plugin_list"; then
      # an interrupted run can leave enabledPlugins in a settings.json that a rerun backs up
      if ((check)); then
        extra_problem "plugin $id" "installed but disabled"
      else
        claude plugin enable --scope user "$id" </dev/null
        extra_done "plugin $id" "enabled"
      fi
    elif ((check)); then
      extra_problem "plugin $id" "not installed"
    else
      claude plugin install --scope user "$id" </dev/null
      extra_done "plugin $id" "installed"
    fi
  done
}

# A writer (bili, Orca, herdr) may have replaced the settings.json link with a file.
adopt_replaced_settings() {
  local src="$REPO/claude/settings.json" bak
  if [[ -f $claude_settings && ! -L $claude_settings ]]; then
    diff -u "$src" "$claude_settings" || true
    bak="$(backup_path "$src")"
    cp -- "$src" "$bak" || die "$src: could not back up to $bak"
    copy_into_repo "$src" "$claude_settings" || die "$claude_settings: adoption failed, left in place"
    make_link "$src" "$claude_settings"
    changed=$((changed + 1))
    echo "$claude_settings: adopted external changes into repo (previous repo copy: $bak)"
  fi
}

install_tools() {
  if ! command -v bili >/dev/null 2>&1; then
    npm install -g --prefix "$HOME/.local" "$BILI_PACKAGE" || die "npm install of $BILI_PACKAGE failed"
    changed=$((changed + 1))
    echo "bili: installed $BILI_PACKAGE"
  fi
  if jq -e 'has("agentmemory")' "$REPO/claude/mcp.json" >/dev/null 2>&1 && ! command -v agent-memory >/dev/null 2>&1; then
    npm install -g --prefix "$HOME/.local" "$AGENTMEMORY_PACKAGE" || die "npm install of $AGENTMEMORY_PACKAGE failed"
    changed=$((changed + 1))
    echo "agent-memory: installed $AGENTMEMORY_PACKAGE"
  fi
}

# --- run -----------------------------------------------------------------------

((do_claude && !check)) && install_tools
((do_pi)) && link_pi
((do_claude)) && link_claude
((do_claude)) && claude_extras
((do_claude && !check)) && adopt_replaced_settings

if ((check)); then
  echo "$problems problems, $ok ok"
  ((problems == 0)) || exit 2
else
  echo "$changed changed, $ok ok"
fi
