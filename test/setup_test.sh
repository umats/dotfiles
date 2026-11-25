#!/usr/bin/env bash
# Tests for setup.sh. Each test runs in a subshell with a fake HOME, a fake repo
# and a PATH made only of stubs plus a few symlinked system tools.
set -u

HERE="$(dirname "$(readlink -f "${BASH_SOURCE[0]}")")"
SOURCE_REPO="$(dirname "$HERE")"
TOOL_NAMES=(bash jq readlink dirname basename mktemp date ln mv cp rm mkdir cat diff grep sed printf env cmp sort chmod git touch tr head wc tail)

fail() {
  echo "    $*" >&2
  exit 1
}

# --- stubs ------------------------------------------------------------------

write_stubs() {
  local stub="$1" templates="$2"
  mkdir -p "$stub" "$templates"

  cat >"$stub/claude" <<'EOF'
#!/usr/bin/env bash
echo "claude $*" >>"$HOME/calls.log"
S="$HOME/.stub"; CJ="$HOME/.claude.json"
mkdir -p "$S"
[[ -f $S/plugins.json ]] || cp "$STUB_FIXTURES/plugin-list.json" "$S/plugins.json"
[[ -f $S/marketplaces.json ]] || cp "$STUB_FIXTURES/marketplace-list.json" "$S/marketplaces.json"
edit() { local tmp; tmp=$(mktemp); jq "$@" >"$tmp" && cat "$tmp" >"$file"; rm -f "$tmp"; }
case "$1 ${2:-}" in
  "mcp get") jq -e --arg n "$3" '.mcpServers[$n]' "$CJ" ;;
  "mcp add-json")
    [[ -f $CJ ]] || echo '{}' >"$CJ"
    file=$CJ edit --arg n "$5" --argjson v "$6" '.mcpServers[$n]=$v' "$CJ" ;;
  "mcp remove") file=$CJ edit --arg n "$5" 'del(.mcpServers[$n])' "$CJ" ;;
  "plugin marketplace")
    case "$3" in
      list) cat "$S/marketplaces.json" ;;
      add)
        case "$4" in */claude) name=dotfiles ;; *) name=${4##*/} ;; esac
        file=$S/marketplaces.json edit --arg n "$name" --arg s "$4" '. + [{name:$n,source:$s}]' "$S/marketplaces.json" ;;
    esac ;;
  "plugin list") cat "$S/plugins.json" ;;
  "plugin install")
    file=$S/plugins.json edit --arg id "$5" '. + [{id:$id,version:"1.0.0",scope:"user",enabled:true}]' "$S/plugins.json" ;;
  "plugin enable")
    file=$S/plugins.json edit --arg id "$5" 'map(if .id == $id then .enabled = true else . end)' "$S/plugins.json" ;;
esac
exit 0
EOF

  cat >"$stub/npm" <<'EOF'
#!/usr/bin/env bash
echo "npm $*" >>"$HOME/calls.log"
[[ ${STUB_NPM_FAIL:-} == 1 ]] && { echo "npm: simulated failure" >&2; exit 1; }
# npm install -g --prefix PREFIX PKG@VERSION
prefix="$4"; pkg="${5%@*}"
mkdir -p "$prefix/bin"
case "$pkg" in
  billion-context) cp "$STUB_TEMPLATES/bili" "$prefix/bin/bili" ;;
  myagentmemory) cp "$STUB_TEMPLATES/agent-memory" "$prefix/bin/agent-memory" ;;
esac
exit 0
EOF

  cat >"$templates/bili" <<'EOF'
#!/usr/bin/env bash
echo "bili $*" >>"$HOME/calls.log"
[[ "$1 ${2:-} ${3:-}" == "plugin install claude" ]] || exit 0
f="$HOME/.claude/settings.json"; CJ="$HOME/.claude.json"
mkdir -p "$HOME/.claude"
[[ -e $f ]] || echo '{}' >"$f"
tmp=$(mktemp)
jq '.env.ANTHROPIC_BASE_URL="http://127.0.0.1:18790"' "$f" >"$tmp"
if [[ ${STUB_BILI_RENAME:-} == 1 ]]; then mv "$tmp" "$f"; else cat "$tmp" >"$f"; rm -f "$tmp"; fi
[[ -f $CJ ]] || echo '{}' >"$CJ"
tmp=$(mktemp)
jq '.mcpServers.bili={command:"bili"}' "$CJ" >"$tmp" && cat "$tmp" >"$CJ"; rm -f "$tmp"
exit 0
EOF

  cat >"$templates/agent-memory" <<'EOF'
#!/usr/bin/env bash
echo "agent-memory $*" >>"$HOME/calls.log"
exit 0
EOF
  chmod +x "$stub"/* "$templates"/*
}

# --- environment ------------------------------------------------------------

make_tools_dir() {
  local dir="$1" skip="${2:-}" name path
  mkdir -p "$dir"
  for name in "${TOOL_NAMES[@]}"; do
    [[ $name == "$skip" ]] && continue
    path="$(command -v "$name")" || fail "outer PATH lacks $name"
    ln -s "$path" "$dir/$name"
  done
}

new_env() {
  local v
  for v in $(compgen -v | grep -E '^(XDG_|CLAUDE_CONFIG_DIR$)' || true); do unset "$v"; done
  T="$(readlink -f "$(mktemp -d)")"
  trap 'rm -rf "$T"' EXIT
  export HOME="$T/home"
  mkdir -p "$HOME"
  unset STUB_NPM_FAIL STUB_BILI_RENAME
  export STUB_FIXTURES="$HERE/fixtures" STUB_TEMPLATES="$T/templates"
  STUB="$T/stub"
  write_stubs "$STUB" "$STUB_TEMPLATES"
  make_tools_dir "$T/tools"
  TPATH="$STUB:$T/tools"

  REPOX="$T/repo"
  mkdir -p "$REPOX/pi" "$REPOX/claude/agents"
  cp "$SOURCE_REPO/setup.sh" "$REPOX/setup.sh" || fail "cannot copy setup.sh"
  local f
  for f in AGENTS.md claude-bridge.json context-roll.json mcp.json model-aliases.json pi-vcc-config.json settings.json web-search.json; do
    echo "pi $f" >"$REPOX/pi/$f"
  done
  echo '{}' >"$REPOX/claude/settings.json"
  echo '{}' >"$REPOX/claude/bili.json"
  echo '{"rea":{"command":"~/bin/rea"}}' >"$REPOX/claude/mcp.json"
  echo "agent" >"$REPOX/claude/agents/a.md"
  git -C "$REPOX" -c init.defaultBranch=main init -q
  git -C "$REPOX" add -A
  git -C "$REPOX" -c user.email=t@t -c user.name=t commit -q -m fixture
}

# run_setup ARGS... -> sets rc, output in $T/out (stdin: $ANSWER if set, else /dev/null)
run_setup() {
  if [[ -n ${ANSWER:-} ]]; then
    printf '%s\n' "$ANSWER" | PATH="$TPATH" "$REPOX/setup.sh" "$@" >"$T/out" 2>&1 && rc=0 || rc=$?
  else
    PATH="$TPATH" "$REPOX/setup.sh" "$@" </dev/null >"$T/out" 2>&1 && rc=0 || rc=$?
  fi
}

assert_rc() { [[ $rc == "$1" ]] || fail "exit $rc, expected $1; output: $(cat "$T/out")"; }
assert_out() { grep -Fq -- "$1" "$T/out" || fail "output lacks '$1': $(cat "$T/out")"; }
assert_link_to() { [[ -L $1 && "$(readlink -f "$1")" == "$(readlink -f "$2")" ]] || fail "$1 is not a link to $2"; }

ALL_LINKS() {
  local f
  for f in AGENTS.md claude-bridge.json context-roll.json mcp.json model-aliases.json pi-vcc-config.json settings.json; do
    echo "$HOME/.pi/agent/$f $REPOX/pi/$f"
  done
  echo "$HOME/.pi/web-search.json $REPOX/pi/web-search.json"
  echo "$HOME/.claude/settings.json $REPOX/claude/settings.json"
  echo "$HOME/.claude/agents $REPOX/claude/agents"
  echo "$HOME/.claude/CLAUDE.md $REPOX/pi/AGENTS.md"
  echo "$HOME/.config/billion-context/billion-context.json $REPOX/claude/bili.json"
}

# --- tests ------------------------------------------------------------------

test_fresh_home_links_all() {
  new_env
  run_setup all
  assert_rc 0
  local dest src
  while read -r dest src; do assert_link_to "$dest" "$src"; done < <(ALL_LINKS)
  [[ "$(jq -r '.mcpServers.rea.command' "$HOME/.claude.json")" == "$HOME/bin/rea" ]] || fail "rea command not expanded"
}

test_real_file_backed_up() {
  new_env
  mkdir -p "$HOME/.claude"
  printf '{"x":1}' >"$HOME/.claude/settings.json"
  run_setup all
  assert_rc 0
  local b
  b=("$HOME"/.claude/settings.json.bak-*)
  [[ -f ${b[0]} ]] || fail "no backup"
  [[ "$(cat "${b[0]}")" == '{"x":1}' ]] || fail "backup content differs"
  [[ -L $HOME/.claude/settings.json ]] || fail "dest not a link"
  assert_out '--- '
  assert_out '+{"x":1}'
}

test_backup_name_collision() {
  new_env
  printf '#!/usr/bin/env bash\necho 20250101-000000\n' >"$STUB/date"
  chmod +x "$STUB/date"
  mkdir -p "$HOME/.claude"
  echo new >"$HOME/.claude/settings.json"
  echo old >"$HOME/.claude/settings.json.bak-20250101-000000"
  run_setup all
  assert_rc 0
  [[ "$(cat "$HOME/.claude/settings.json.bak-20250101-000000")" == old ]] || fail "old backup clobbered"
  [[ "$(cat "$HOME/.claude/settings.json.bak-20250101-000000-1")" == new ]] || fail "new backup missing"
  [[ -L $HOME/.claude/settings.json ]] || fail "dest not a link"
}

test_link_to_dir_replaced() {
  new_env
  mkdir -p "$T/other" "$HOME/.claude"
  ln -s "$T/other" "$HOME/.claude/agents"
  run_setup all
  assert_rc 0
  assert_link_to "$HOME/.claude/agents" "$REPOX/claude/agents"
  [[ -z "$(ls -A "$T/other")" ]] || fail "old target was written to"
}

test_second_run_is_noop() {
  new_env
  run_setup all
  assert_rc 0
  : >"$HOME/calls.log"
  run_setup all
  assert_rc 0
  ! grep -Eq ' (install|add|add-json|remove)( |$)' "$HOME/calls.log" || fail "second run changed things: $(cat "$HOME/calls.log")"
  ! grep -Eq '^(bili|npm) ' "$HOME/calls.log" || fail "second run called bili/npm"
  compgen -G "$HOME/.claude/*.bak-*" >/dev/null && fail "backup created"
  assert_out '0 changed'
}

test_npm_failure_links_nothing() {
  new_env
  export STUB_NPM_FAIL=1
  run_setup all
  assert_rc 1
  [[ -z "$(find "$HOME" -type l)" ]] || fail "links were created"
}

test_bili_replacing_link_is_adopted() {
  new_env
  export STUB_BILI_RENAME=1
  run_setup all
  assert_rc 0
  [[ -L $HOME/.claude/settings.json ]] || fail "settings.json is not a link"
  grep -Fq ANTHROPIC_BASE_URL "$REPOX/claude/settings.json" || fail "repo lacks bili env"
  assert_out 'adopted external changes into repo'
  local baks=("$REPOX"/claude/settings.json.bak-*)
  [[ -f ${baks[0]} && "$(cat "${baks[0]}")" == '{}' ]] || fail "repo settings.json not backed up before adopt"
}

test_mcp_changed_config_reapplied() {
  new_env
  run_setup all
  assert_rc 0
  echo '{"rea":{"command":"~/bin/rea2"}}' >"$REPOX/claude/mcp.json"
  : >"$HOME/calls.log"
  run_setup all
  assert_rc 0
  local r a
  r="$(grep -n '^claude mcp remove' "$HOME/calls.log" | head -n1 | cut -d: -f1)" || true
  a="$(grep -n '^claude mcp add-json' "$HOME/calls.log" | head -n1 | cut -d: -f1)" || true
  [[ -n $r && -n $a && $r -lt $a ]] || fail "expected remove then add-json: $(cat "$HOME/calls.log")"
  [[ "$(jq -r '.mcpServers.rea.command' "$HOME/.claude.json")" == "$HOME/bin/rea2" ]] || fail "new command not registered"
}

test_check_clean_exits_0() {
  new_env
  run_setup all
  assert_rc 0
  ln -s "$T/nowhere" "$HOME/.pi/agent/agents"
  run_setup all --check
  assert_rc 0
  assert_out 'warning'
  [[ -L $HOME/.pi/agent/agents ]] || fail "dangling link was touched"
}

replace_with_plain_file() {
  rm "$HOME/.claude/CLAUDE.md"
  echo "edited" >"$HOME/.claude/CLAUDE.md"
}

test_check_detects_replaced_link() {
  new_env
  run_setup all
  replace_with_plain_file
  run_setup all --check
  assert_rc 2
  assert_out "$HOME/.claude/CLAUDE.md"
  assert_out '+edited'
  [[ ! -L $HOME/.claude/CLAUDE.md ]] || fail "file was changed in check mode"
}

test_check_adopt() {
  new_env
  run_setup all
  replace_with_plain_file
  ANSWER=a run_setup all --check
  [[ "$(cat "$REPOX/pi/AGENTS.md")" == edited ]] || fail "repo src not updated: $(cat "$T/out")"
  assert_link_to "$HOME/.claude/CLAUDE.md" "$REPOX/pi/AGENTS.md"
}

test_check_adopt_refuses_dirty_src() {
  new_env
  run_setup all
  echo dirty >"$REPOX/pi/AGENTS.md"
  replace_with_plain_file
  ANSWER=a run_setup all --check
  [[ "$(cat "$REPOX/pi/AGENTS.md")" == dirty ]] || fail "dirty src overwritten"
  [[ ! -L $HOME/.claude/CLAUDE.md ]] || fail "dest was relinked"
  assert_out 'uncommitted'
}

test_check_adopt_refuses_untracked_src() {
  new_env
  run_setup all
  git -C "$REPOX" rm -q --cached pi/AGENTS.md
  replace_with_plain_file
  ANSWER=a run_setup all --check
  [[ "$(cat "$REPOX/pi/AGENTS.md")" == "pi AGENTS.md" ]] || fail "untracked src overwritten"
  [[ ! -L $HOME/.claude/CLAUDE.md ]] || fail "dest was relinked"
  assert_out 'uncommitted'
}

test_check_adopt_copy_failure() {
  new_env
  [[ $(id -u) != 0 ]] || fail "cannot test write permission as root"
  run_setup all
  replace_with_plain_file
  chmod a-w "$REPOX/pi" "$REPOX/pi/AGENTS.md"
  ANSWER=a run_setup all --check
  chmod u+w "$REPOX/pi" "$REPOX/pi/AGENTS.md"
  assert_rc 2
  [[ ! -L $HOME/.claude/CLAUDE.md && "$(cat "$HOME/.claude/CLAUDE.md")" == edited ]] || fail "plain file was lost"
  assert_out 'not adopted'
}

test_real_dir_backed_up() {
  new_env
  mkdir -p "$HOME/.claude/agents"
  echo keep >"$HOME/.claude/agents/f"
  run_setup all
  assert_rc 0
  local b
  b=("$HOME"/.claude/agents.bak-*)
  [[ "$(cat "${b[0]}/f")" == keep ]] || fail "dir not backed up"
  assert_link_to "$HOME/.claude/agents" "$REPOX/claude/agents"
}

test_new_machine_no_claude_json() {
  new_env
  echo '{"env":{"ANTHROPIC_BASE_URL":"http://127.0.0.1:18790"}}' >"$REPOX/claude/settings.json"
  [[ ! -e $HOME/.claude.json ]] || fail "precondition"
  run_setup all
  assert_rc 0
  [[ "$(grep -c '^bili plugin install claude' "$HOME/calls.log")" == 1 ]] || fail "bili installer not called exactly once"
}

test_disabled_plugin_enabled() {
  new_env
  run_setup all
  assert_rc 0
  local S=$HOME/.stub tmp
  tmp=$(mktemp)
  jq 'map(if .id == "superpowers@claude-plugins-official" then .enabled = false else . end)' "$S/plugins.json" >"$tmp" && mv "$tmp" "$S/plugins.json"
  run_setup all --check
  assert_rc 2
  assert_out 'disabled'
  : >"$HOME/calls.log"
  run_setup all
  assert_rc 0
  grep -Fxq 'claude plugin enable --scope user superpowers@claude-plugins-official' "$HOME/calls.log" || fail "not enabled: $(cat "$HOME/calls.log")"
  ! grep -q 'plugin install' "$HOME/calls.log" || fail "reinstalled"
  run_setup all --check
  assert_rc 0
}

test_check_restore() {
  new_env
  run_setup all
  replace_with_plain_file
  ANSWER=r run_setup all --check
  assert_link_to "$HOME/.claude/CLAUDE.md" "$REPOX/pi/AGENTS.md"
  local b
  b=("$HOME"/.claude/CLAUDE.md.bak-*)
  [[ "$(cat "${b[0]}")" == edited ]] || fail "backup lacks plain file content"
}

test_missing_tool_fails_early() {
  new_env
  make_tools_dir "$T/tools-nojq" jq
  TPATH="$STUB:$T/tools-nojq"
  run_setup all
  assert_rc 1
  assert_out jq
  [[ -z "$(find "$HOME" -type l)" ]] || fail "links were created"
}

test_runs_from_other_cwd() {
  new_env
  mkdir -p "$HOME/linkdir"
  ln -s "$REPOX/setup.sh" "$HOME/linkdir/setup.sh"
  (cd / && PATH="$TPATH" "$HOME/linkdir/setup.sh" pi </dev/null >"$T/out" 2>&1) || fail "failed: $(cat "$T/out")"
  assert_link_to "$HOME/.pi/agent/AGENTS.md" "$REPOX/pi/AGENTS.md"
}

test_pi_only_touches_pi() {
  new_env
  run_setup pi
  assert_rc 0
  [[ ! -e $HOME/.claude && ! -e $HOME/.config && ! -e $HOME/.claude.json ]] || fail "claude files created"
  [[ ! -f $HOME/calls.log ]] || ! grep -Eq '^(claude|bili|npm) ' "$HOME/calls.log" || fail "claude tools called"
  assert_link_to "$HOME/.pi/agent/settings.json" "$REPOX/pi/settings.json"
}

# --- runner -----------------------------------------------------------------

main() {
  local failed=0 t
  for t in $(compgen -A function | grep '^test_' | sort); do
    if ("$t"); then
      echo "PASS ${t#test_}"
    else
      echo "FAIL ${t#test_}"
      failed=1
    fi
  done
  return "$failed"
}

main
