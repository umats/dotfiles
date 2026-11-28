#!/usr/bin/env bash
# Tests for setup.sh. Each test runs in a subshell with a fake HOME, a fake repo
# and a PATH made only of stubs plus a few symlinked system tools.
set -u

HERE="$(dirname "$(readlink -f "${BASH_SOURCE[0]}")")"
SOURCE_REPO="$(dirname "$HERE")"
TOOL_NAMES=(bash jq readlink dirname basename mktemp date ln mv cp rm mkdir cat diff grep sed printf env cmp sort chmod git touch tr head wc tail find test sh)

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
set_enabled() {
  local f="$HOME/.claude/settings.json"
  mkdir -p "$HOME/.claude"; [[ -e $f ]] || echo '{}' >"$f"
  file=$f edit --arg id "$1" '.enabledPlugins[$id] = true' "$f"
}
case "$1 ${2:-}" in
  "mcp get") jq -e --arg n "$3" '.mcpServers[$n]' "$CJ" ;;
  "mcp add-json")
    [[ -f $CJ ]] || echo '{}' >"$CJ"
    file=$CJ edit --arg n "$5" --argjson v "$6" '.mcpServers[$n]=$v' "$CJ" ;;
  "mcp remove")
    [[ ${STUB_IGNORE_REMOVE:-} == 1 ]] && exit 0
    if [[ $4 == local ]]; then
      file=$CJ edit --arg n "$5" --arg p "$PWD" 'del(.projects[$p].mcpServers[$n])' "$CJ"
    else
      file=$CJ edit --arg n "$5" 'del(.mcpServers[$n])' "$CJ"
    fi ;;
  "plugin marketplace")
    case "$3" in
      list) cat "$S/marketplaces.json" ;;
      add)
        case "$4" in */claude) name=dotfiles ;; *) name=${4##*/} ;; esac
        if [[ $4 == /* ]]; then
          [[ ${STUB_IGNORE_ADD:-} == 1 ]] && exit 0
          file=$S/marketplaces.json edit --arg n "$name" --arg s "$4" 'map(select(.name != $n)) + [{name:$n,source:"directory",path:$s}]' "$S/marketplaces.json"
        else
          file=$S/marketplaces.json edit --arg n "$name" --arg s "$4" '. + [{name:$n,source:$s}]' "$S/marketplaces.json"
        fi ;;
      remove)
        [[ ${STUB_IGNORE_REMOVE:-} == 1 ]] && exit 0
        file=$S/marketplaces.json edit --arg n "$4" 'map(select(.name != $n))' "$S/marketplaces.json" ;;
    esac ;;
  "plugin list") cat "$S/plugins.json" ;;
  "plugin install")
    file=$S/plugins.json edit --arg id "$5" '. + [{id:$id,version:"1.0.0",scope:"user",enabled:true}]' "$S/plugins.json"
    set_enabled "$5" ;;
  "plugin uninstall")
    [[ ${STUB_IGNORE_REMOVE:-} == 1 || ${STUB_IGNORE_UNINSTALL:-} == 1 ]] && exit 0
    file=$S/plugins.json edit --arg id "$4" 'map(select(.id != $id or .scope != "user"))' "$S/plugins.json"
    IP=$HOME/.claude/plugins/installed_plugins.json
    [[ -f $IP ]] && file=$IP edit --arg id "$4" \
      'if .plugins[$id] then .plugins[$id] |= map(select(.scope != "user")) else . end | if (.plugins[$id] // [] | length) == 0 then del(.plugins[$id]) else . end' "$IP" ;;
  "plugin enable")
    file=$S/plugins.json edit --arg id "$5" 'map(if .id == $id then .enabled = true else . end)' "$S/plugins.json"
    set_enabled "$5" ;;
esac
exit 0
EOF

  cat >"$stub/npm" <<'EOF'
#!/usr/bin/env bash
echo "npm $*" >>"$HOME/calls.log"
[[ ${STUB_NPM_FAIL:-} == 1 ]] && { echo "npm: simulated failure" >&2; exit 1; }
if [[ $1 == uninstall ]]; then
  # npm uninstall --legacy-peer-deps --prefix DIR PKG...
  dir="$4"; shift 4
  for pkg in "$@"; do
    tmp=$(mktemp)
    jq --arg p "$pkg" 'del(.dependencies[$p])' "$dir/package.json" >"$tmp" && cat "$tmp" >"$dir/package.json"
    rm -f "$tmp"
    rm -rf "${dir:?}/node_modules/$pkg"
  done
  exit 0
fi
# npm install -g --prefix PREFIX PKG@VERSION
prefix="$4"; pkg="${5%@*}"
mkdir -p "$prefix/bin"
case "$pkg" in
  billion-context) cp "$STUB_TEMPLATES/bili" "$prefix/bin/bili" ;;
esac
exit 0
EOF

  cat >"$templates/bili" <<'EOF'
#!/usr/bin/env bash
echo "bili $*" >>"$HOME/calls.log"
[[ "$1 ${2:-} ${3:-}" == "plugin install claude" ]] || exit 0
f="$HOME/.claude/settings.json"; CJ="$HOME/.claude.json"
port=$(jq -r '.claude.nativePort // 18790' "${XDG_CONFIG_HOME:-$HOME/.config}/billion-context/billion-context.json")
mkdir -p "$HOME/.claude"
[[ -e $f ]] || echo '{}' >"$f"
tmp=$(mktemp)
# like bili: replaces its managed env keys and hook group
jq --arg u "http://127.0.0.1:$port/bili/https://api.anthropic.com" '.env.ANTHROPIC_BASE_URL=$u | .env.DISABLE_AUTO_COMPACT="1"
  | .hooks.SessionStart = ([.hooks.SessionStart[]? | select(any(.hooks[]?; .command | contains("billion-context/")) | not)]
    + [{hooks:[{type:"command",command:"node /x/billion-context/dist/boot.js"}]}])' "$f" >"$tmp"
cat "$tmp" >"$f"; rm -f "$tmp"
[[ -f $CJ ]] || echo '{}' >"$CJ"
tmp=$(mktemp)
jq --arg p "http://127.0.0.1:$port" '.mcpServers.bili={command:"bili",env:{BILI_MCP_PROXY:$p}}' "$CJ" >"$tmp" && cat "$tmp" >"$CJ"; rm -f "$tmp"
exit 0
EOF

  cat >"$stub/id" <<'EOF'
#!/usr/bin/env bash
echo "${STUB_USER:-tester}"
EOF

  # uv is a stub in $STUB only (never in TOOL_NAMES: that would link the real uv).
  cat >"$stub/uv" <<'EOF'
#!/usr/bin/env bash
echo "uv $*" >>"$HOME/calls.log"
[[ ${STUB_UV_FAIL:-} == 1 ]] && { echo "uv: simulated failure" >&2; exit 1; }
if [[ "$*" == "tool install --managed-python basic-memory" ]]; then
  mkdir -p "$HOME/.local/bin"
  printf '#!/usr/bin/env bash\nexit 0\n' >"$HOME/.local/bin/basic-memory"
  chmod +x "$HOME/.local/bin/basic-memory"
fi
exit 0
EOF
  cat >"$stub/systemctl" <<'EOF2'
#!/usr/bin/env bash
echo "systemctl $*" >>"$HOME/calls.log"
[[ $2 == cat && ${STUB_BILI_UNIT:-} != 1 ]] && exit 1
[[ $2 == is-active && ${STUB_BILI_INACTIVE:-} == 1 ]] && exit 3
exit 0
EOF2
  # ssh: logs its options and target, then runs the command like a remote non-login shell
  # would: in the target's own fake HOME (STUB_SSH_ROOT/<target>).
  cat >"$stub/ssh" <<'EOF3'
#!/usr/bin/env bash
opts=()
while (($#)); do
  case "$1" in
    -o) opts+=("$1" "$2"); shift 2 ;;
    -n) opts+=("$1"); exec </dev/null; shift ;; # like real ssh -n: don't read the caller's stdin
    -t) opts+=("$1"); shift ;;
    *) break ;;
  esac
done
target="$1"; shift
echo "ssh ${opts[*]} $target" >>"$HOME/ssh.log"
for t in ${STUB_SSH_FAIL:-}; do
  [[ $t == "$target" ]] && { echo "ssh: connect to host failed" >&2; exit 255; }
done
cmd="$*" # real ssh joins the remote command words with spaces
[[ $cmd == *-lc* ]] || { echo "stub ssh: not a login shell" >&2; exit 99; }
mkdir -p "$STUB_SSH_ROOT/$target"
HOME="$STUB_SSH_ROOT/$target" SHELL="${0%/*}/loginsh" exec "${STUB_REAL_ZSH:-sh}" -c "$cmd"
EOF3
  # $SHELL on the remote: logs its first argument, then drops -l (a real login shell would
  # reset PATH and lose the stubs).
  cat >"$stub/loginsh" <<'EOF3'
#!/usr/bin/env bash
echo "$1" >>"$HOME/loginsh.log"
exec "${STUB_REAL_ZSH:-sh}" -c "$2"
EOF3
  chmod +x "$stub"/* "$templates"/*
}

# --- environment ------------------------------------------------------------

make_tools_dir() {
  local dir="$1" skip="${2:-}" name path
  mkdir -p "$dir"
  for name in "${TOOL_NAMES[@]}"; do
    [[ $name == "$skip" ]] && continue
    path="$(type -P "$name")" || fail "outer PATH lacks $name"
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
  unset STUB_BILI_UNIT STUB_BILI_INACTIVE STUB_NPM_FAIL STUB_UV_FAIL STUB_USER STUB_IGNORE_REMOVE STUB_IGNORE_UNINSTALL STUB_SSH_FAIL
  export STUB_FIXTURES="$HERE/fixtures" STUB_TEMPLATES="$T/templates"
  STUB="$T/stub"
  write_stubs "$STUB" "$STUB_TEMPLATES"
  make_tools_dir "$T/tools"
  TPATH="$STUB:$T/tools"

  REPOX="$T/repo"
  mkdir -p "$REPOX/agents/pi" "$REPOX/agents/claude/agents" "$REPOX/home/.config/app"
  cp "$SOURCE_REPO/setup.sh" "$REPOX/setup.sh" || fail "cannot copy setup.sh"
  local f
  for f in AGENTS.md claude-bridge.json context-roll.json mcp.json model-aliases.json pi-vcc-config.json settings.json web-search.json; do
    echo "pi $f" >"$REPOX/agents/pi/$f"
  done
  echo '{"packages":[]}' >"$REPOX/agents/pi/settings.json"
  echo '{"env":{"DISABLE_TELEMETRY":"1"}}' >"$REPOX/agents/claude/settings.json"
  echo '{"claude":{"nativePort":18790}}' >"$REPOX/agents/claude/bili.json"
  echo '{"rea":{"command":"~/bin/rea"},"basic-memory":{"command":"basic-memory","args":["mcp"]}}' >"$REPOX/agents/claude/mcp.json"
  echo "agent" >"$REPOX/agents/claude/agents/a.md"
  echo "zshrc" >"$REPOX/home/.zshrc"
  echo "conf" >"$REPOX/home/.config/app/conf"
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
    echo "$HOME/.pi/agent/$f $REPOX/agents/pi/$f"
  done
  echo "$HOME/.pi/web-search.json $REPOX/agents/pi/web-search.json"
  echo "$HOME/.claude/agents $REPOX/agents/claude/agents"
  echo "$HOME/.claude/CLAUDE.md $REPOX/agents/pi/AGENTS.md"
  echo "$HOME/.zshrc $REPOX/home/.zshrc"
  echo "$HOME/.config/app/conf $REPOX/home/.config/app/conf"
}

# --- tests ------------------------------------------------------------------

test_fresh_home_links_all() {
  new_env
  run_setup all
  assert_rc 0
  local dest src
  while read -r dest src; do assert_link_to "$dest" "$src"; done < <(ALL_LINKS)
  [[ "$(jq -r '.mcpServers.rea.command' "$HOME/.claude.json")" == "$HOME/bin/rea" ]] || fail "rea command not expanded"
  local s="$HOME/.claude/settings.json" b="$HOME/.config/billion-context/billion-context.json"
  [[ -f $s && ! -L $s && -f $b && ! -L $b ]] || fail "settings/bili config not plain files"
  jq -e '.env.DISABLE_TELEMETRY == "1" and (.env.ANTHROPIC_BASE_URL | startswith("http://127.0.0.1:18790/")) and .enabledPlugins["ponytail@ponytail"]' "$s" >/dev/null || fail "settings wrong: $(cat "$s")"
  [[ "$(jq '.claude.nativePort' "$b")" == 18790 ]] || fail "bili port wrong"
  [[ -z "$(git -C "$REPOX" status --porcelain)" ]] || fail "repo changed: $(git -C "$REPOX" status --porcelain)"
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
  jq -e '(has("x") | not) and .env.DISABLE_TELEMETRY == "1"' "$HOME/.claude/settings.json" >/dev/null || fail "not rewritten from repo"
  assert_out '--- '
  assert_out '+  "x": 1'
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
  jq -e '.env.DISABLE_TELEMETRY' "$HOME/.claude/settings.json" >/dev/null || fail "not rewritten from repo"
}

test_link_to_dir_replaced() {
  new_env
  mkdir -p "$T/other" "$HOME/.claude"
  ln -s "$T/other" "$HOME/.claude/agents"
  run_setup all
  assert_rc 0
  assert_link_to "$HOME/.claude/agents" "$REPOX/agents/claude/agents"
  [[ -z "$(ls -A "$T/other")" ]] || fail "old target was written to"
}

test_second_run_is_noop() {
  new_env
  run_setup all
  assert_rc 0
  : >"$HOME/calls.log"
  run_setup all
  assert_rc 0
  ! grep -Eq ' (install|add|add-json|remove|uninstall)( |$)' "$HOME/calls.log" || fail "second run changed things: $(cat "$HOME/calls.log")"
  ! grep -Eq '^(bili|npm|uv) ' "$HOME/calls.log" || fail "second run called bili/npm/uv"
  compgen -G "$HOME/.claude/*.bak-*" >/dev/null && fail "backup created"
  assert_out '0 changed'
  [[ -z "$(git -C "$REPOX" status --porcelain)" ]] || fail "repo changed"
}

test_npm_failure_links_nothing() {
  new_env
  export STUB_NPM_FAIL=1
  run_setup all
  assert_rc 1
  [[ -z "$(find "$HOME" -type l)" ]] || fail "links were created"
  [[ ! -e $HOME/.claude/settings.json ]] || fail "settings written"
}

test_settings_link_migrated_keeping_bili_parts() {
  settle
  local s="$HOME/.claude/settings.json" before
  before="$(jq -S . "$s")"
  cp "$s" "$REPOX/agents/claude/settings.json"
  cp "$s" "$T/repo-copy"
  ln -sfn "$REPOX/agents/claude/settings.json" "$s"
  run_setup all --check
  assert_rc 2
  assert_out 'is a link (setup.sh converts it to a copy)'
  [[ -L $s ]] || fail "check changed the link"
  run_setup all
  assert_rc 0
  assert_out 'link replaced by a copy'
  [[ -f $s && ! -L $s ]] || fail "still a link"
  [[ "$(jq -S . "$s")" == "$before" ]] || fail "bili/plugin parts lost: $(cat "$s")"
  cmp -s "$T/repo-copy" "$REPOX/agents/claude/settings.json" || fail "repo file written"
  ! grep -q '^bili ' "$HOME/calls.log" || fail "bili reinstalled"
  git -C "$REPOX" checkout -q agents/claude/settings.json
  run_setup all
  assert_rc 0
  assert_out '0 changed'
}

test_settings_local_edit_restored_or_adopted() {
  settle
  local s="$HOME/.claude/settings.json" tmp="$T/tmp.json"
  jq '.theme = "light"' "$s" >"$tmp" && cp "$tmp" "$s"
  ANSWER=s run_setup all --check
  assert_rc 2
  assert_out '+  "theme": "light"'
  run_setup all
  assert_rc 0
  local b=("$s".bak-*)
  jq -e '.theme == "light"' "${b[0]}" >/dev/null || fail "edit not backed up"
  jq -e '(has("theme") | not) and (.env.ANTHROPIC_BASE_URL | startswith("http://127.0.0.1:18790/")) and .enabledPlugins["ponytail@ponytail"] and (.hooks.SessionStart | length == 1)' "$s" >/dev/null || fail "restore lost bili/plugin parts: $(cat "$s")"
  ! grep -q '^bili ' "$HOME/calls.log" || fail "bili reinstalled"
  jq '.theme = "light"' "$s" >"$tmp" && cp "$tmp" "$s"
  ANSWER=a run_setup all --check
  assert_rc 0
  jq -e '.theme == "light" and .env == {"DISABLE_TELEMETRY":"1"} and (has("enabledPlugins") | not) and (has("hooks") | not)' "$REPOX/agents/claude/settings.json" >/dev/null || fail "adopted wrong: $(cat "$REPOX/agents/claude/settings.json")"
}

test_settings_invalid_json_rewritten() {
  settle
  echo nope >"$HOME/.claude/settings.json"
  run_setup all
  assert_rc 0
  local b=("$HOME"/.claude/settings.json.bak-*)
  [[ "$(cat "${b[0]}")" == nope ]] || fail "not backed up"
  jq -e '.env.ANTHROPIC_BASE_URL' "$HOME/.claude/settings.json" >/dev/null || fail "bili not reinstalled"
  run_setup all
  assert_out '0 changed'
}

test_bili_port_per_user() {
  settle
  export STUB_USER=umats
  run_setup all --check
  assert_rc 2
  assert_out 'bili: not set up'
  assert_out 'billion-context.json: setup.sh rewrites it'
  run_setup all
  assert_rc 0
  [[ "$(jq '.claude.nativePort' "$HOME/.config/billion-context/billion-context.json")" == 18791 ]] || fail "port not 18791"
  jq -e '.env.ANTHROPIC_BASE_URL | startswith("http://127.0.0.1:18791/")' "$HOME/.claude/settings.json" >/dev/null || fail "BASE_URL port"
  [[ "$(jq -r '.mcpServers.bili.env.BILI_MCP_PROXY' "$HOME/.claude.json")" == http://127.0.0.1:18791 ]] || fail "mcp port"
  [[ "$(jq '.hooks.SessionStart | length' "$HOME/.claude/settings.json")" == 1 ]] || fail "bili hooks duplicated"
  run_setup all
  assert_out '0 changed'
  [[ "$(jq '.claude.nativePort' "$REPOX/agents/claude/bili.json")" == 18790 ]] || fail "repo bili.json changed"
}

test_mcp_changed_config_reapplied() {
  new_env
  run_setup all
  assert_rc 0
  echo '{"rea":{"command":"~/bin/rea2"}}' >"$REPOX/agents/claude/mcp.json"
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
  [[ "$(cat "$REPOX/agents/pi/AGENTS.md")" == edited ]] || fail "repo src not updated: $(cat "$T/out")"
  assert_link_to "$HOME/.claude/CLAUDE.md" "$REPOX/agents/pi/AGENTS.md"
}

test_check_adopt_refuses_dirty_src() {
  new_env
  run_setup all
  echo dirty >"$REPOX/agents/pi/AGENTS.md"
  replace_with_plain_file
  ANSWER=a run_setup all --check
  [[ "$(cat "$REPOX/agents/pi/AGENTS.md")" == dirty ]] || fail "dirty src overwritten"
  [[ ! -L $HOME/.claude/CLAUDE.md ]] || fail "dest was relinked"
  assert_out 'uncommitted'
}

test_check_adopt_refuses_untracked_src() {
  new_env
  run_setup all
  git -C "$REPOX" rm -q --cached agents/pi/AGENTS.md
  replace_with_plain_file
  ANSWER=a run_setup all --check
  [[ "$(cat "$REPOX/agents/pi/AGENTS.md")" == "pi AGENTS.md" ]] || fail "untracked src overwritten"
  [[ ! -L $HOME/.claude/CLAUDE.md ]] || fail "dest was relinked"
  assert_out 'uncommitted'
}

test_check_adopt_copy_failure() {
  new_env
  [[ $(id -u) != 0 ]] || fail "cannot test write permission as root"
  run_setup all
  replace_with_plain_file
  chmod a-w "$REPOX/agents/pi" "$REPOX/agents/pi/AGENTS.md"
  ANSWER=a run_setup all --check
  chmod u+w "$REPOX/agents/pi" "$REPOX/agents/pi/AGENTS.md"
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
  assert_link_to "$HOME/.claude/agents" "$REPOX/agents/claude/agents"
}

test_new_machine_no_claude_json() {
  new_env
  mkdir -p "$HOME/.claude"
  echo '{"env":{"DISABLE_TELEMETRY":"1","ANTHROPIC_BASE_URL":"http://127.0.0.1:18790/bili/x"}}' >"$HOME/.claude/settings.json"
  [[ ! -e $HOME/.claude.json ]] || fail "precondition"
  run_setup all
  assert_rc 0
  [[ "$(grep -c '^bili plugin install claude' "$HOME/calls.log")" == 1 ]] || fail "bili installer not called exactly once"
  assert_out 'login PATH'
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
  assert_link_to "$HOME/.claude/CLAUDE.md" "$REPOX/agents/pi/AGENTS.md"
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
  [[ ! -e $HOME/.claude/settings.json ]] || fail "settings written"
}

test_runs_from_other_cwd() {
  new_env
  mkdir -p "$HOME/linkdir"
  ln -s "$REPOX/setup.sh" "$HOME/linkdir/setup.sh"
  (cd / && PATH="$TPATH" "$HOME/linkdir/setup.sh" pi </dev/null >"$T/out" 2>&1) || fail "failed: $(cat "$T/out")"
  assert_link_to "$HOME/.pi/agent/AGENTS.md" "$REPOX/agents/pi/AGENTS.md"
}

test_pi_only_touches_pi() {
  new_env
  run_setup pi
  assert_rc 0
  [[ ! -e $HOME/.claude && ! -e $HOME/.config && ! -e $HOME/.claude.json ]] || fail "claude files created"
  [[ ! -f $HOME/calls.log ]] || ! grep -Eq '^(claude|bili|npm|uv) ' "$HOME/calls.log" || fail "claude tools called"
  assert_link_to "$HOME/.pi/agent/settings.json" "$REPOX/agents/pi/settings.json"
}

test_basic_memory_installed_once() {
  new_env
  run_setup all
  assert_rc 0
  assert_out 'basic-memory: installed'
  [[ "$(grep -Fxc 'uv tool install --managed-python basic-memory' "$HOME/calls.log")" == 1 ]] || fail "uv install not called exactly once: $(cat "$HOME/calls.log")"
  [[ -x $HOME/.local/bin/basic-memory ]] || fail "basic-memory not installed"
  [[ "$(jq -c '.mcpServers["basic-memory"]' "$HOME/.claude.json")" == '{"command":"basic-memory","args":["mcp"]}' ]] || fail "basic-memory not registered: $(jq -c .mcpServers "$HOME/.claude.json")"
  : >"$HOME/calls.log"
  run_setup all
  assert_rc 0
  ! grep -q '^uv ' "$HOME/calls.log" || fail "second run called uv"
}

test_check_works_without_uv() {
  new_env
  run_setup all
  assert_rc 0
  rm "$STUB/uv"
  run_setup all --check
  assert_rc 0
}

test_apply_without_uv_fails_early() {
  new_env
  rm "$STUB/uv"
  run_setup all
  assert_rc 1
  assert_out uv
  [[ -z "$(find "$HOME" -type l)" ]] || fail "links were created"
  [[ ! -e $HOME/.claude/settings.json ]] || fail "settings written"
  [[ ! -e $HOME/.claude.json ]] || fail "claude config changed"
}

test_basic_memory_install_failure_changes_nothing_later() {
  new_env
  export STUB_UV_FAIL=1
  run_setup all
  assert_rc 1
  assert_out 'uv tool install of basic-memory failed'
  [[ -z "$(find "$HOME" -type l)" ]] || fail "links were created"
  [[ ! -e $HOME/.claude/settings.json ]] || fail "settings written"
  [[ ! -e $HOME/.claude.json ]] || fail "claude config changed"
}

test_basic_memory_not_on_path_after_install_dies() {
  new_env
  cat >"$STUB/uv" <<'EOF'
#!/usr/bin/env bash
echo "uv $*" >>"$HOME/calls.log"
exit 0
EOF
  run_setup all
  assert_rc 1
  assert_out 'basic-memory not on PATH after install'
  [[ -z "$(find "$HOME" -type l)" ]] || fail "links were created"
  [[ ! -e $HOME/.claude/settings.json ]] || fail "settings written"
}

test_check_reports_missing_basic_memory() {
  new_env
  run_setup all
  assert_rc 0
  rm "$HOME/.local/bin/basic-memory"
  run_setup all --check
  assert_rc 2
  assert_out 'basic-memory: not installed'
}

test_prune_agentmemory_mcp() {
  new_env
  run_setup all
  assert_rc 0
  jq '.mcpServers.agentmemory={command:"agent-memory"}' "$HOME/.claude.json" >"$T/cj" && cat "$T/cj" >"$HOME/.claude.json"
  run_setup all
  assert_rc 0
  grep -Fxq 'claude mcp remove --scope user agentmemory' "$HOME/calls.log" || fail "agentmemory not removed"
  [[ "$(jq -r '.mcpServers | keys | join(",")' "$HOME/.claude.json")" == basic-memory,bili,rea ]] || fail "wrong servers left"
}

# --- prune tests ------------------------------------------------------------

# Settles a fresh machine (everything declared installed) and clears calls.log.
settle() {
  new_env
  run_setup all
  assert_rc 0
  : >"$HOME/calls.log"
}

# add_plugin ID SCOPE: records an install in the stub plugin list and installed_plugins.json.
add_plugin() {
  local id="$1" scope="$2" ip="$HOME/.claude/plugins/installed_plugins.json" tmp
  tmp=$(mktemp)
  jq --arg id "$id" --arg s "$scope" '. + [{id:$id,version:"1.0.0",scope:$s,enabled:true}]' "$HOME/.stub/plugins.json" >"$tmp" && mv "$tmp" "$HOME/.stub/plugins.json"
  mkdir -p "$(dirname "$ip")"
  [[ -f $ip ]] || echo '{"version":2,"plugins":{}}' >"$ip"
  jq --arg id "$id" --arg s "$scope" '.plugins[$id] += [{scope:$s,version:"1.0.0"}]' "$ip" >"$tmp" && mv "$tmp" "$ip"
  rm -f "$tmp"
}

add_marketplace() {
  local tmp
  tmp=$(mktemp)
  jq --arg n "$1" '. + [{name:$n,source:"github"}]' "$HOME/.stub/marketplaces.json" >"$tmp" && mv "$tmp" "$HOME/.stub/marketplaces.json"
  rm -f "$tmp"
}

# edit_claude_json JQ_ARGS...: rewrites ~/.claude.json with jq.
edit_claude_json() {
  local tmp
  tmp=$(mktemp)
  jq "$@" "$HOME/.claude.json" >"$tmp" && mv "$tmp" "$HOME/.claude.json"
  rm -f "$tmp"
}

find_pruned() {
  local d=("$HOME"/.local/state/dotfiles-setup/pruned-*)
  [[ ${#d[@]} == 1 && -d ${d[0]} ]] || fail "expected exactly one pruned dir, got: ${d[*]}"
  PRUNED="${d[0]}"
}
assert_no_pruned() { ! compgen -G "$HOME/.local/state/dotfiles-setup/pruned-*" >/dev/null || fail "a pruned dir exists"; }
assert_no_removals() { ! grep -Eq ' (remove|uninstall)( |$)' "$HOME/calls.log" || fail "removal called: $(cat "$HOME/calls.log")"; }

test_prune_user_plugin() {
  settle
  add_plugin foo@claude-plugins-official user
  add_plugin bar@claude-plugins-official project
  run_setup all --check
  assert_rc 2
  assert_out 'plugin foo@claude-plugins-official: not in repo'
  ! grep -Fq 'plugin bar@' "$T/out" || fail "project plugin reported"
  ! grep -Fq '@builtin' "$T/out" || fail "builtin plugin reported"
  assert_no_removals
  assert_no_pruned
  run_setup all
  assert_rc 0
  grep -Fxq 'claude plugin uninstall --keep-data foo@claude-plugins-official' "$HOME/calls.log" || fail "no uninstall: $(cat "$HOME/calls.log")"
  [[ "$(grep -c 'plugin uninstall' "$HOME/calls.log")" == 1 ]] || fail "unexpected uninstalls: $(cat "$HOME/calls.log")"
  run_setup all --check
  assert_rc 0
}

test_prune_marketplace() {
  settle
  add_marketplace x
  run_setup all --check
  assert_rc 2
  assert_out 'marketplace x: not in repo'
  assert_no_removals
  run_setup all
  assert_rc 0
  grep -Fxq 'claude plugin marketplace remove x' "$HOME/calls.log" || fail "not removed: $(cat "$HOME/calls.log")"
  run_setup all --check
  assert_rc 0
}

test_prune_marketplace_kept_when_project_plugin_uses_it() {
  settle
  add_marketplace x
  add_plugin bar@x project
  run_setup all --check
  assert_rc 0
  assert_out 'marketplace x still used by bar@x, left alone'
  run_setup all
  assert_rc 0
  assert_out 'marketplace x still used by bar@x, left alone'
  assert_no_removals
  assert_no_pruned
}

test_prune_copies_json_state_before_first_removal() {
  settle
  add_marketplace x
  add_plugin foo@claude-plugins-official user
  cp "$HOME/.claude.json" "$T/orig.json"
  cp "$HOME/.claude/plugins/installed_plugins.json" "$T/orig-installed.json"
  run_setup all
  assert_rc 0
  find_pruned
  cmp -s "$T/orig.json" "$PRUNED/.claude.json" || fail ".claude.json copy differs"
  cmp -s "$T/orig-installed.json" "$PRUNED/.claude/plugins/installed_plugins.json" || fail "installed_plugins.json copy differs"
  [[ "$(stat -c %a "$PRUNED/.claude.json")" == 600 ]] || fail ".claude.json copy is not mode 600"
  [[ "$(stat -c %a "$PRUNED")" == 700 ]] || fail "pruned dir is not mode 700"
  assert_out "$PRUNED"
}

test_prune_creates_no_pruned_dir_in_check_or_noop() {
  settle
  add_marketplace x
  run_setup all --check
  assert_rc 2
  assert_no_pruned
  run_setup all
  assert_rc 0
  find_pruned
  run_setup all
  assert_rc 0
  assert_out '0 changed'
  find_pruned
}

test_prune_marketplace_used_only_by_extra_plugin() {
  settle
  add_marketplace x
  add_plugin foo@x user
  run_setup all --check
  assert_rc 2
  assert_out 'plugin foo@x: not in repo'
  assert_out 'marketplace x: not in repo'
  ! grep -Fq 'still used' "$T/out" || fail "reported as still used in check"
  run_setup all
  assert_rc 0
  grep -Fxq 'claude plugin uninstall --keep-data foo@x' "$HOME/calls.log" || fail "plugin not uninstalled"
  grep -Fxq 'claude plugin marketplace remove x' "$HOME/calls.log" || fail "marketplace not removed"
  run_setup all --check
  assert_rc 0
}

test_prune_ineffective_removal_is_not_a_change() {
  settle
  export STUB_IGNORE_REMOVE=1
  add_plugin foo@claude-plugins-official user
  add_marketplace x
  run_setup all
  assert_rc 0
  assert_out 'removal had no effect'
  assert_out '0 changed'
  assert_out 'left alone'
  run_setup all --check
  assert_rc 2
}

test_prune_marketplace_kept_when_uninstall_fails() {
  settle
  export STUB_IGNORE_UNINSTALL=1
  add_marketplace x
  add_plugin foo@x user
  run_setup all
  assert_rc 0
  assert_out 'marketplace x still used by foo@x, left alone'
  ! grep -Fxq 'claude plugin marketplace remove x' "$HOME/calls.log" || fail "marketplace removed despite installed plugin"
}

test_prune_marketplace_kept_when_installed_state_unreadable() {
  settle
  add_marketplace x
  mkdir -p "$HOME/.claude/plugins"
  echo '{"version":1,"plugins":{"bar@x":["old-layout"]}}' >"$HOME/.claude/plugins/installed_plugins.json"
  run_setup all
  assert_rc 0
  assert_out 'warning: marketplace x: installed plugins unreadable, left alone'
  ! grep -Fxq 'claude plugin marketplace remove x' "$HOME/calls.log" || fail "marketplace removed with unreadable state"
}

test_prune_copies_marketplace_clone_and_plugin_cache() {
  settle
  add_marketplace x
  add_plugin foo@claude-plugins-official user
  mkdir -p "$HOME/.claude/plugins/marketplaces/x" "$HOME/.claude/plugins/cache/claude-plugins-official/foo"
  echo clone >"$HOME/.claude/plugins/marketplaces/x/f"
  echo cache >"$HOME/.claude/plugins/cache/claude-plugins-official/foo/f"
  run_setup all
  assert_rc 0
  find_pruned
  [[ "$(cat "$PRUNED/.claude/plugins/marketplaces/x/f")" == clone ]] || fail "marketplace clone not copied"
  [[ "$(cat "$PRUNED/.claude/plugins/cache/claude-plugins-official/foo/f")" == cache ]] || fail "plugin cache not copied"
  [[ -f $HOME/.claude/plugins/marketplaces/x/f ]] || fail "clone was moved, not copied"
}

test_prune_one_pruned_dir_per_run() {
  settle
  add_plugin foo@claude-plugins-official user
  edit_claude_json '.mcpServers["code-review-graph"]={command:"x"}'
  mkdir -p "$HOME/.claude/skills/foo"
  echo '{}' >"$HOME/.mcp.json"
  run_setup all
  assert_rc 0
  find_pruned
}

test_prune_one_pruned_dir_for_all_kinds() {
  settle
  set_pi_packages '[]'
  add_plugin foo@claude-plugins-official user
  edit_claude_json '.mcpServers["code-review-graph"]={command:"x"}'
  mkdir -p "$HOME/.claude/skills/foo"
  add_pi_npm_dep extra
  add_pi_clone github.com/a/b
  run_setup all
  assert_rc 0
  find_pruned
  [[ -d $PRUNED/.claude/skills/foo && -d $PRUNED/.pi/agent/npm/node_modules/extra && -d $PRUNED/.pi/agent/git/github.com/a/b ]] || fail "not all kinds in the one pruned dir"
  [[ -f $PRUNED/.claude.json ]] || fail "no .claude.json copy"
}

test_prune_unwritable_pruned_dir_dies() {
  settle
  [[ $(id -u) != 0 ]] || fail "cannot test write permission as root"
  echo '{"mcpServers":{"x":{}}}' >"$HOME/.mcp.json"
  mkdir -p "$T/ro"
  chmod a-w "$T/ro"
  export XDG_STATE_HOME="$T/ro"
  run_setup all
  chmod u+w "$T/ro"
  assert_rc 1
  [[ -f $HOME/.mcp.json ]] || fail "file was removed"
}

test_prune_skips_linked_container_dir() {
  settle
  mkdir -p "$T/shared/foo"
  ln -s "$T/shared" "$HOME/.claude/skills"
  run_setup all --check
  assert_rc 0
  assert_out "$HOME/.claude/skills is a link, left alone"
  run_setup all
  assert_rc 0
  assert_out "is a link, left alone"
  [[ -d $T/shared/foo ]] || fail "linked dir entries were touched"
  assert_no_pruned
}

test_prune_plugin_at_user_and_project_scope() {
  settle
  add_marketplace x
  add_plugin foo@x user
  add_plugin foo@x project
  run_setup all
  assert_rc 0
  [[ "$(grep -c 'plugin uninstall' "$HOME/calls.log")" == 1 ]] || fail "expected one uninstall: $(cat "$HOME/calls.log")"
  jq -e '.plugins["foo@x"] | length == 1 and .[0].scope == "project"' "$HOME/.claude/plugins/installed_plugins.json" >/dev/null || fail "project entry lost"
  assert_out 'marketplace x still used by foo@x, left alone'
  ! grep -Fxq 'claude plugin marketplace remove x' "$HOME/calls.log" || fail "marketplace removed"
}

test_prune_keeps_hooks_referenced_by_repo_settings() {
  settle
  mkdir -p "$HOME/.claude/hooks"
  echo a >"$HOME/.claude/hooks/new.sh"
  echo b >"$HOME/.claude/hooks/other.sh"
  echo "{\"hooks\":{\"x\":\"bash '$HOME/.claude/hooks/new.sh'\"}}" >"$REPOX/agents/claude/settings.json"
  run_setup all
  assert_rc 0
  [[ -f $HOME/.claude/hooks/new.sh ]] || fail "referenced hook was moved"
  [[ ! -e $HOME/.claude/hooks/other.sh ]] || fail "unreferenced hook kept"
  find_pruned
  [[ "$(cat "$PRUNED/.claude/hooks/other.sh")" == b ]] || fail "hook not in pruned dir"
}

test_check_reports_hook_only_in_plain_settings() {
  settle
  mkdir -p "$HOME/.claude/hooks"
  echo a >"$HOME/.claude/hooks/x.sh"
  rm "$HOME/.claude/settings.json"
  echo "{\"hooks\":{\"x\":\"bash '$HOME/.claude/hooks/x.sh'\"}}" >"$HOME/.claude/settings.json"
  ANSWER=s run_setup all --check
  assert_rc 2
  assert_out 'x.sh: not in repo'
  [[ -f $HOME/.claude/hooks/x.sh ]] || fail "check moved hook"
}

test_prune_user_mcp() {
  settle
  edit_claude_json '.mcpServers["code-review-graph"]={command:"x"}'
  run_setup all --check
  assert_rc 2
  assert_out 'mcp code-review-graph: not in repo'
  assert_no_removals
  run_setup all
  assert_rc 0
  grep -Fxq 'claude mcp remove --scope user code-review-graph' "$HOME/calls.log" || fail "not removed"
  [[ "$(jq -r '.mcpServers | keys | join(",")' "$HOME/.claude.json")" == basic-memory,bili,rea ]] || fail "wrong servers left: $(jq -c .mcpServers "$HOME/.claude.json")"
  run_setup all --check
  assert_rc 0
}

test_prune_local_scope_mcp() {
  settle
  mkdir -p "$T/proj"
  # shellcheck disable=SC2016 # $p and $g are jq variables
  edit_claude_json --arg p "$T/proj" --arg g "$T/gone" '.projects={($p):{mcpServers:{foo:{command:"x"}}},($g):{mcpServers:{bar:{command:"y"}}}}'
  run_setup all --check
  assert_rc 2
  assert_out 'mcp foo'
  assert_out "$T/gone"
  assert_no_removals
  run_setup all
  assert_rc 0
  grep -Fxq 'claude mcp remove --scope local foo' "$HOME/calls.log" || fail "local entry not removed"
  [[ "$(jq -c --arg p "$T/proj" '.projects[$p].mcpServers' "$HOME/.claude.json")" == '{}' ]] || fail "foo still registered"
  jq -e --arg g "$T/gone" '.projects[$g].mcpServers.bar' "$HOME/.claude.json" >/dev/null || fail "entry of missing project was edited"
  run_setup all --check
  assert_rc 0
  assert_out 'left alone'
}

test_prune_home_mcp_json_moved() {
  settle
  echo '{"mcpServers":{"code-review-graph":{}}}' >"$HOME/.mcp.json"
  run_setup all --check
  assert_rc 2
  assert_out '.mcp.json'
  [[ -f $HOME/.mcp.json ]] || fail "moved in check mode"
  run_setup all
  assert_rc 0
  [[ ! -e $HOME/.mcp.json ]] || fail ".mcp.json still in place"
  find_pruned
  [[ "$(cat "$PRUNED/.mcp.json")" == '{"mcpServers":{"code-review-graph":{}}}' ]] || fail "contents differ"
  run_setup all --check
  assert_rc 0
}

test_prune_claude_dirs_moved_and_kept() {
  settle
  mkdir -p "$HOME/.claude/skills/foo" "$HOME/.claude/skills/synced" "$HOME/.claude/skills/orca-cli" "$HOME/.claude/skills/.hidden" "$HOME/.claude/commands" "$HOME/.claude/hooks" "$HOME/.claude/rules"
  echo s >"$HOME/.claude/skills/foo/SKILL.md"
  echo c >"$HOME/.claude/commands/acp-cache.md"
  echo c >"$HOME/.claude/commands/mine.md"
  echo h >"$HOME/.claude/hooks/herdr-agent-state.sh"
  echo r >"$HOME/.claude/rules/r.md"
  run_setup all --check
  assert_rc 2
  assert_out 'skill foo'
  assert_out 'command mine.md'
  assert_out 'rule r.md'
  [[ -d $HOME/.claude/skills/foo ]] || fail "moved in check mode"
  run_setup all
  assert_rc 0
  find_pruned
  [[ "$(cat "$PRUNED/.claude/skills/foo/SKILL.md")" == s ]] || fail "skill not in pruned dir"
  [[ -f $PRUNED/.claude/commands/mine.md && -f $PRUNED/.claude/rules/r.md ]] || fail "entries not in pruned dir"
  local kept
  for kept in skills/synced skills/orca-cli skills/.hidden commands/acp-cache.md hooks/herdr-agent-state.sh; do
    [[ -e $HOME/.claude/$kept ]] || fail "$kept was moved"
  done
  [[ ! -e $HOME/.claude/skills/foo && ! -e $HOME/.claude/commands/mine.md ]] || fail "extras still in place"
  run_setup all
  assert_rc 0
  assert_out '0 changed'
  compgen -G "$HOME/.claude/*/*.bak-*" >/dev/null && fail "backup created"
  find_pruned
}

# --- pi prune tests ---------------------------------------------------------

# set_pi_packages JSON_ARRAY: sets .packages in the repo's agents/pi/settings.json.
set_pi_packages() {
  echo "{\"packages\":$1}" >"$REPOX/agents/pi/settings.json"
}

# add_pi_npm_dep NAME: records a dependency and its node_modules dir.
add_pi_npm_dep() {
  local dir="$HOME/.pi/agent/npm" tmp
  mkdir -p "$dir/node_modules/$1"
  echo "code $1" >"$dir/node_modules/$1/index.js"
  [[ -f $dir/package.json ]] || echo '{"dependencies":{}}' >"$dir/package.json"
  tmp=$(mktemp)
  jq --arg n "$1" '.dependencies[$n]="1.0.0"' "$dir/package.json" >"$tmp" && mv "$tmp" "$dir/package.json"
  rm -f "$tmp"
}

# add_pi_clone REL: creates a git clone dir (HOME/.pi/agent/git/REL with a .git dir).
add_pi_clone() {
  mkdir -p "$HOME/.pi/agent/git/$1/.git"
  echo "clone $1" >"$HOME/.pi/agent/git/$1/f"
}

assert_no_npm_removals() { ! grep -Eq '^npm uninstall' "$HOME/calls.log" || fail "npm uninstall called: $(cat "$HOME/calls.log")"; }

test_pi_prune_npm_packages() {
  settle
  set_pi_packages '["npm:keep","npm:@x/y","npm:pkg@1.2.3","npm:@x/z@1.2.3",{"source":"npm:objpkg@2.0.0"}]'
  local n
  for n in keep @x/y pkg @x/z objpkg extra @s/p nodir; do add_pi_npm_dep "$n"; done
  rm -rf "$HOME/.pi/agent/npm/node_modules/nodir"
  echo lock >"$HOME/.pi/agent/npm/package-lock.json"
  cp "$HOME/.pi/agent/npm/package.json" "$T/orig-package.json"
  run_setup pi --check
  assert_rc 2
  assert_out 'pi npm package extra: not in repo'
  assert_out 'pi npm package @s/p: not in repo'
  assert_out 'pi npm package nodir: not in repo'
  ! grep -Fq 'pi npm package keep' "$T/out" || fail "declared package reported"
  assert_no_npm_removals
  assert_no_pruned
  run_setup pi
  assert_rc 0
  grep -Fxq "npm uninstall --legacy-peer-deps --prefix $HOME/.pi/agent/npm @s/p extra nodir" "$HOME/calls.log" || fail "wrong uninstall call: $(cat "$HOME/calls.log")"
  find_pruned
  [[ "$(cat "$PRUNED/.pi/agent/npm/node_modules/extra/index.js")" == "code extra" ]] || fail "extra not copied"
  [[ "$(cat "$PRUNED/.pi/agent/npm/node_modules/@s/p/index.js")" == "code @s/p" ]] || fail "scoped package not copied"
  [[ ! -e $PRUNED/.pi/agent/npm/node_modules/nodir ]] || fail "nonexistent dir invented"
  cmp -s "$T/orig-package.json" "$PRUNED/.pi/agent/npm/package.json" || fail "package.json not copied"
  [[ "$(cat "$PRUNED/.pi/agent/npm/package-lock.json")" == lock ]] || fail "package-lock.json not copied"
  [[ "$(jq -r '.dependencies | keys | join(",")' "$HOME/.pi/agent/npm/package.json")" == "@x/y,@x/z,keep,objpkg,pkg" ]] || fail "wrong deps left"
  [[ -d $HOME/.pi/agent/npm/node_modules/@x/z ]] || fail "declared package removed"
  run_setup pi --check
  assert_rc 0
  : >"$HOME/calls.log"
  run_setup pi
  assert_rc 0
  assert_out '0 changed'
  assert_no_npm_removals
}

test_pi_prune_npm_skipped_for_unparsable_entry() {
  settle
  set_pi_packages '["npm:github:u/r"]'
  add_pi_npm_dep extra
  run_setup pi --check
  assert_rc 0
  assert_out 'warning: pi npm pruning skipped'
  run_setup pi
  assert_rc 0
  assert_out 'warning: pi npm pruning skipped'
  assert_no_npm_removals
  assert_no_pruned
}

test_pi_check_works_without_npm() {
  settle
  add_pi_npm_dep extra
  rm "$STUB/npm"
  run_setup pi --check
  assert_rc 2
  assert_out 'pi npm package extra'
}

test_pi_apply_without_npm_fails_early() {
  new_env
  rm "$STUB/npm"
  run_setup pi
  assert_rc 1
  assert_out npm
  [[ -z "$(find "$HOME" -type l)" ]] || fail "links were created"
  [[ ! -e $HOME/.claude/settings.json ]] || fail "settings written"
}

test_pi_prune_npm_failure_warns_then_recovers() {
  settle
  add_pi_npm_dep extra
  export STUB_NPM_FAIL=1
  run_setup pi
  assert_rc 0
  assert_out 'warning'
  assert_out 'extra: removal had no effect'
  assert_out '0 changed'
  assert_out 'left alone'
  [[ -d $HOME/.pi/agent/npm/node_modules/extra ]] || fail "package removed despite failure"
  unset STUB_NPM_FAIL
  run_setup pi
  assert_rc 0
  assert_out '1 changed'
  run_setup pi --check
  assert_rc 0
}

test_pi_prune_git_clones() {
  settle
  set_pi_packages '["git:github.com/obra/superpowers@v1","git:gitlab.com/g/sub/r.git"]'
  add_pi_clone github.com/a/b
  add_pi_clone github.com/obra/superpowers
  mkdir -p "$HOME/.pi/agent/git/github.com/obra/superpowers/sub/.git"
  add_pi_clone gitlab.com/g/sub
  mkdir -p "$HOME/.pi/agent/git/gitlab.com/g/sub/r/.git"
  run_setup pi --check
  assert_rc 2
  assert_out 'pi git clone github.com/a/b: not in repo'
  ! grep -Fq 'superpowers' "$T/out" || fail "declared clone reported"
  ! grep -Fq 'gitlab.com' "$T/out" || fail "parent of declared clone reported"
  assert_no_pruned
  run_setup pi
  assert_rc 0
  find_pruned
  [[ "$(cat "$PRUNED/.pi/agent/git/github.com/a/b/f")" == "clone github.com/a/b" ]] || fail "clone not in pruned dir"
  [[ ! -e $HOME/.pi/agent/git/github.com/a/b ]] || fail "clone still in place"
  [[ -d $HOME/.pi/agent/git/github.com/obra/superpowers/sub/.git && -d $HOME/.pi/agent/git/gitlab.com/g/sub/r/.git && -d $HOME/.pi/agent/git/gitlab.com/g/sub/.git ]] || fail "declared or nested clone moved"
  run_setup pi --check
  assert_rc 0
}

test_pi_prune_git_keeps_repo_inside_declared_dir_without_git() {
  settle
  set_pi_packages '["git:github.com/obra/superpowers"]'
  mkdir -p "$HOME/.pi/agent/git/github.com/obra/superpowers/sub/.git"
  run_setup pi --check
  assert_rc 0
  run_setup pi
  assert_rc 0
  [[ -d $HOME/.pi/agent/git/github.com/obra/superpowers/sub/.git ]] || fail "repo inside declared dir moved"
}

test_pi_prune_npm_skipped_for_tarball_entry() {
  settle
  set_pi_packages '["npm:foo-1.0.0.tgz"]'
  add_pi_npm_dep foo
  run_setup pi --check
  assert_rc 0
  assert_out 'warning: pi npm pruning skipped'
  run_setup pi
  assert_rc 0
  assert_out 'warning: pi npm pruning skipped'
  [[ -d $HOME/.pi/agent/npm/node_modules/foo ]] || fail "foo removed"
}

test_pi_prune_git_skipped_for_unparsable_entry() {
  settle
  set_pi_packages '["https://example.com/u/r"]'
  add_pi_clone github.com/a/b
  run_setup pi --check
  assert_rc 0
  assert_out 'warning: pi git pruning skipped'
  run_setup pi
  assert_rc 0
  assert_out 'warning: pi git pruning skipped'
  [[ -d $HOME/.pi/agent/git/github.com/a/b ]] || fail "clone moved"
  assert_no_pruned
}

test_pi_prune_files_moved_and_kept() {
  settle
  local a="$HOME/.pi/agent"
  mkdir -p "$a/extensions" "$a/skills/foo" "$a/prompts"
  echo e >"$a/extensions/foo.ts"
  echo e >"$a/extensions/orca-x.ts"
  echo e >"$a/extensions/herdr-agent-state.ts"
  echo e >"$a/extensions/.hidden.ts"
  echo p >"$a/prompts/p.md"
  echo s >"$a/skills/foo/SKILL.md"
  run_setup pi --check
  assert_rc 2
  assert_out 'pi extension foo.ts: not in repo'
  assert_out 'pi prompt p.md'
  assert_out 'pi skill foo'
  [[ -f $a/extensions/foo.ts ]] || fail "moved in check mode"
  run_setup pi
  assert_rc 0
  find_pruned
  [[ -f $PRUNED/.pi/agent/extensions/foo.ts && -f $PRUNED/.pi/agent/prompts/p.md && -f $PRUNED/.pi/agent/skills/foo/SKILL.md ]] || fail "not in pruned dir"
  [[ ! -e $a/extensions/foo.ts ]] || fail "extra still in place"
  [[ -f $a/extensions/orca-x.ts && -f $a/extensions/herdr-agent-state.ts && -f $a/extensions/.hidden.ts ]] || fail "kept file moved"
  run_setup pi --check
  assert_rc 0
}

test_pi_prune_skips_linked_container_dir() {
  settle
  mkdir -p "$T/shared"
  echo e >"$T/shared/foo.ts"
  ln -s "$T/shared" "$HOME/.pi/agent/extensions"
  run_setup pi
  assert_rc 0
  assert_out "$HOME/.pi/agent/extensions is a link, left alone"
  [[ -f $T/shared/foo.ts ]] || fail "linked dir entries were touched"
  assert_no_pruned
}

test_claude_part_does_not_prune_pi() {
  settle
  add_pi_npm_dep extra
  add_pi_clone github.com/a/b
  mkdir -p "$HOME/.pi/agent/extensions"
  echo e >"$HOME/.pi/agent/extensions/foo.ts"
  run_setup claude
  assert_rc 0
  assert_no_npm_removals
  [[ -d $HOME/.pi/agent/npm/node_modules/extra && -d $HOME/.pi/agent/git/github.com/a/b && -f $HOME/.pi/agent/extensions/foo.ts ]] || fail "pi things touched"
  assert_no_pruned
}

test_pi_prune_skipped_when_settings_was_plain_file() {
  settle
  add_pi_npm_dep extra
  add_pi_clone github.com/a/b
  rm "$HOME/.pi/agent/settings.json"
  echo '{"packages":["npm:extra"]}' >"$HOME/.pi/agent/settings.json"
  run_setup pi
  assert_rc 0
  assert_link_to "$HOME/.pi/agent/settings.json" "$REPOX/agents/pi/settings.json"
  assert_out 'warning: pi prune skipped'
  assert_no_npm_removals
  [[ -d $HOME/.pi/agent/git/github.com/a/b ]] || fail "clone moved"
  run_setup pi
  assert_rc 0
  grep -q '^npm uninstall' "$HOME/calls.log" || fail "second run did not prune"
}

test_bili_proxy_service() {
  jq -e '.native.attachExternal == true' "$SOURCE_REPO/agents/claude/bili.json" >/dev/null || fail "repo bili.json lacks native.attachExternal"
  new_env
  export STUB_BILI_UNIT=1
  run_setup claude
  assert_rc 0
  grep -Fxq 'systemctl --user cat --no-pager bili-proxy.service' "$HOME/calls.log" || fail "cat without --no-pager"
  grep -Fxq 'systemctl --user restart bili-proxy.service' "$HOME/calls.log" || fail "no restart: $(cat "$HOME/calls.log")"
  assert_out 'bili-proxy: restarted'
  : >"$HOME/calls.log"
  run_setup claude
  assert_rc 0
  grep -Fxq 'systemctl --user start bili-proxy.service' "$HOME/calls.log" || fail "no start: $(cat "$HOME/calls.log")"
  ! grep -q 'systemctl --user restart' "$HOME/calls.log" || fail "second run restarted"
  new_env
  run_setup claude
  assert_rc 0
  ! grep -Eq 'systemctl --user (restart|start)' "$HOME/calls.log" || fail "started without unit"
  assert_out 'bili-proxy: no user unit'
  new_env
  export STUB_BILI_UNIT=1 STUB_BILI_INACTIVE=1
  run_setup claude
  assert_rc 0
  assert_out 'bili-proxy: restart failed'
}

# --- home -------------------------------------------------------------------

test_home_links_tracked_files() {
  new_env
  run_setup home
  assert_rc 0
  assert_link_to "$HOME/.zshrc" "$REPOX/home/.zshrc"
  assert_link_to "$HOME/.config/app/conf" "$REPOX/home/.config/app/conf"
  [[ ! -e $HOME/.pi && ! -e $HOME/.claude ]] || fail "pi/claude files created"
  run_setup home
  assert_rc 0
  assert_out '0 changed, 2 ok'
  run_setup home --check
  assert_rc 0
  ! grep -Fq 'login PATH' "$T/out" || fail "PATH warning shown for home"
}

test_home_untracked_file_not_linked() {
  new_env
  echo junk >"$REPOX/home/.DS_Store"
  run_setup home
  assert_rc 0
  [[ ! -e $HOME/.DS_Store ]] || fail "untracked file linked"
}

test_home_check_reports_plain_file() {
  new_env
  run_setup home
  # home/.config/app/conf sorts before home/.zshrc: the prompt must not eat the next file
  rm "$HOME/.config/app/conf" "$HOME/.zshrc"
  echo edited >"$HOME/.config/app/conf"
  run_setup home --check
  assert_rc 2
  assert_out "$HOME/.config/app/conf"
  assert_out '+edited'
  assert_out "$HOME/.zshrc"
  assert_out '2 problems'
  [[ ! -L $HOME/.config/app/conf ]] || fail "file was changed in check mode"
  ANSWER=r run_setup home --check
  assert_link_to "$HOME/.config/app/conf" "$REPOX/home/.config/app/conf"
}

test_home_nix_store_link_left_alone() {
  new_env
  ln -s /nix/store/x-home-manager-files/.zshrc "$HOME/.zshrc"
  run_setup home --check
  assert_rc 2
  assert_out 'managed by home-manager'
  run_setup home
  assert_rc 0
  assert_out '1 left alone'
  [[ "$(readlink "$HOME/.zshrc")" == /nix/store/x-home-manager-files/.zshrc ]] || fail "nix link was replaced"
  assert_link_to "$HOME/.config/app/conf" "$REPOX/home/.config/app/conf"
}

# The bash files and the PowerShell profile are linked on Windows only (PowerShell under cygpath -O).
test_home_windows_only_files() {
  new_env
  export MSYS=winsymlinks:nativestrict # native links on a Git Bash host even when OSTYPE says linux
  mkdir -p "$REPOX/home/.config/powershell"
  echo '# b' >"$REPOX/home/.bashrc"
  echo '# p' >"$REPOX/home/.config/powershell/Microsoft.PowerShell_profile.ps1"
  git -C "$REPOX" add -A
  OSTYPE=linux-gnu run_setup home
  assert_rc 0
  [[ ! -e $HOME/.bashrc && ! -e $HOME/.config/powershell ]] || fail "Windows-only file linked on linux"
  OSTYPE=linux-gnu run_setup home --check
  assert_rc 0
  printf '#!/bin/sh
[ "$1" = -O ] && echo "$HOME/Docs" || echo "$2"
' >"$STUB/cygpath"
  chmod +x "$STUB/cygpath"
  OSTYPE=msys run_setup home
  assert_rc 0
  assert_link_to "$HOME/.bashrc" "$REPOX/home/.bashrc"
  assert_link_to "$HOME/Docs/WindowsPowerShell/Microsoft.PowerShell_profile.ps1" "$REPOX/home/.config/powershell/Microsoft.PowerShell_profile.ps1"
}

test_home_needs_git_repo() {
  new_env
  rm -rf "$REPOX/.git"
  run_setup home
  assert_rc 1
  [[ -z "$(find "$HOME" -type l)" ]] || fail "links were created"
}

test_home_needs_git_tool() {
  new_env
  make_tools_dir "$T/tools-nogit" git
  TPATH="$STUB:$T/tools-nogit"
  run_setup home
  assert_rc 1
  assert_out git
}

# --- zsh plugins ------------------------------------------------------------

# Local upstream repo $T/up/NAME with one commit; prints its HEAD.
mk_upstream() {
  local up="$T/up/$1"
  mkdir -p "$up"
  git -C "$up" -c init.defaultBranch=main init -q
  echo "$1" >"$up/f"
  git -C "$up" add f
  git -C "$up" -c user.email=t@t -c user.name=t commit -q -m one
  git -C "$up" rev-parse HEAD
}

# After new_env: a zsh stub, upstreams a (pinned by sha) and s (pinned by annotated tag), and the fake repo's zsh-plugins.txt.
plugin_fixture() {
  printf '#!/usr/bin/env bash\nexit 0\n' >"$STUB/zsh"
  chmod +x "$STUB/zsh"
  A_SHA="$(mk_upstream a)"
  mk_upstream s >/dev/null
  git -C "$T/up/s" -c user.email=t@t -c user.name=t tag -a -m rel 0.7.0
  printf '# pins\n\nalias-tips|%s|%s\nzsh-syntax-highlighting|%s|0.7.0\n' "$T/up/a" "$A_SHA" "$T/up/s" >"$REPOX/zsh-plugins.txt"
  PA="$HOME/.local/share/zsh/plugins/alias-tips"
  PS="$HOME/.local/share/zsh/plugins/zsh-syntax-highlighting"
}

test_zsh_plugins_cloned_then_noop() {
  new_env
  plugin_fixture
  run_setup home --check
  assert_rc 2
  assert_out 'missing'
  [[ ! -e $PA ]] || fail "check cloned"
  run_setup home
  assert_rc 0
  [[ "$(git -C "$PA" rev-parse HEAD)" == "$A_SHA" ]] || fail "alias-tips not at pin"
  [[ "$(git -C "$PS" rev-parse HEAD)" == "$(git -C "$T/up/s" rev-parse '0.7.0^{commit}')" ]] || fail "tag pin not checked out"
  [[ "$(git -C "$PA" config core.autocrlf)" == false && "$(git -C "$PA" config core.eol)" == lf && "$(git -C "$PA" config core.symlinks)" == true ]] || fail "clone config not persisted"
  run_setup home
  assert_rc 0
  assert_out '0 changed'
  run_setup home --check
  assert_rc 0
}

test_zsh_plugins_moved_pin_updated() {
  new_env
  plugin_fixture
  run_setup home
  assert_rc 0
  echo more >>"$T/up/a/f"
  git -C "$T/up/a" -c user.email=t@t -c user.name=t commit -q -am two
  local new
  new="$(git -C "$T/up/a" rev-parse HEAD)"
  sed -i "s/$A_SHA/$new/" "$REPOX/zsh-plugins.txt"
  run_setup home --check
  assert_rc 2
  assert_out 'not at'
  run_setup home
  assert_rc 0
  assert_out '1 changed'
  [[ "$(git -C "$PA" rev-parse HEAD)" == "$new" ]] || fail "not updated to the moved pin"
}

test_zsh_plugins_non_git_dir_left_alone() {
  new_env
  plugin_fixture
  mkdir -p "$PA"
  echo mine >"$PA/f"
  run_setup home
  assert_rc 0
  assert_out 'not a git clone'
  assert_out '1 left alone'
  [[ "$(cat "$PA/f")" == mine ]] || fail "dir was touched"
  [[ -d $PS/.git ]] || fail "other plugin not cloned"
}

test_zsh_plugins_unreachable_url_warns() {
  new_env
  plugin_fixture
  printf 'alias-tips|file://%s/nowhere|abc\nzsh-syntax-highlighting|%s|0.7.0\n' "$T" "$T/up/s" >"$REPOX/zsh-plugins.txt"
  run_setup home
  assert_rc 0
  assert_out 'failed'
  assert_out '1 left alone'
  [[ -d $PS/.git ]] || fail "later plugin not cloned"
}

test_zsh_plugins_bad_rev_removes_clone() {
  new_env
  plugin_fixture
  printf 'alias-tips|%s|0000000000000000000000000000000000000000\n' "$T/up/a" >"$REPOX/zsh-plugins.txt"
  run_setup home
  assert_rc 0
  assert_out 'clone removed'
  [[ ! -e $HOME/.local/share/zsh/plugins/alias-tips ]] || fail "unpinned clone left in place"
}

test_zsh_plugins_skipped_without_zsh() {
  new_env
  plugin_fixture
  rm "$STUB/zsh"
  run_setup home
  assert_rc 0
  [[ ! -e $HOME/.local/share/zsh ]] || fail "plugins cloned without zsh"
}

# --- deploy -----------------------------------------------------------------

# new_env plus a bare origin, the fake repo pushed to it, and a clone of it under HOME
# (setup.sh deploys the repo it lives in, which must be under HOME). Targets are fake homes
# in $T/remote.
deploy_env() {
  new_env
  # Remote commands run under the real zsh (the remote login shell is zsh on some hosts).
  # Resolved before PATH is restricted; empty if zsh is missing, then the stub uses sh.
  STUB_REAL_ZSH="$(command -v zsh || true)"
  export STUB_REAL_ZSH
  # NixOS's /etc/zshenv resets PATH unless it believes it already ran.
  export __NIXOS_SET_ENVIRONMENT_DONE=1 __ETC_ZSHENV_SOURCED=1
  git -c init.defaultBranch=main init -q --bare "$T/origin.git"
  git -C "$REPOX" remote add origin "$T/origin.git"
  git -C "$REPOX" push -q origin main
  mkdir -p "$HOME/iac"
  git clone -q "$T/origin.git" "$HOME/iac/dotfiles"
  LOCAL="$HOME/iac/dotfiles"
  export STUB_SSH_ROOT="$T/remote"
}

# run_deploy ARGS... -> sets rc, output in $T/out (stdin: $ANSWER if set, else /dev/null; never a terminal)
run_deploy() {
  if [[ -n ${ANSWER:-} ]]; then
    printf '%s\n' "$ANSWER" | PATH="$TPATH" "$LOCAL/setup.sh" "$@" >"$T/out" 2>&1 && rc=0 || rc=$?
  else
    PATH="$TPATH" "$LOCAL/setup.sh" "$@" </dev/null >"$T/out" 2>&1 && rc=0 || rc=$?
  fi
}

# Commit FILE (content "x") to origin through a scratch clone.
push_to_origin() {
  git clone -q "$T/origin.git" "$T/scratch"
  mkdir -p "$(dirname "$T/scratch/$1")"
  echo x >"$T/scratch/$1"
  git -C "$T/scratch" add "$1"
  git -C "$T/scratch" -c user.email=t@t -c user.name=t commit -q -m "add $1"
  git -C "$T/scratch" push -q origin main
}

test_deploy_clones_and_links() {
  deploy_env
  run_deploy home --deploy a@h1,b@h2
  assert_rc 0
  [[ -d $T/remote/a@h1/iac/dotfiles/.git ]] || fail "a@h1 not cloned"
  assert_link_to "$T/remote/b@h2/.zshrc" "$T/remote/b@h2/iac/dotfiles/home/.zshrc"
  assert_out 'a@h1: ok'
  assert_out 'b@h2: ok'
  assert_out 'deploy: 2 ok, 0 problems, 0 skipped, 0 failed'
  [[ ! -e $HOME/.zshrc ]] || fail "local setup ran"
  grep -Fq -- '-o BatchMode=yes -o ConnectTimeout=10 -n a@h1' "$HOME/ssh.log" || fail "ssh args: $(cat "$HOME/ssh.log")"
  # $SHELL was expanded on the remote side and got -lc
  grep -Fq -- '-lc' "$T/remote/a@h1/loginsh.log" || fail "remote shell not started as login shell"
}

test_deploy_pulls_existing_clone() {
  deploy_env
  run_deploy home --deploy a@h1
  assert_rc 0
  push_to_origin home/.extra
  run_deploy home --deploy a@h1
  assert_rc 0
  [[ -L $T/remote/a@h1/.extra ]] || fail "new file not linked after pull"
}

test_deploy_failing_target_continues() {
  deploy_env
  STUB_SSH_FAIL=b@h2 run_deploy home --deploy a@h1,b@h2,c@h3
  assert_rc 1
  assert_out 'b@h2: failed (exit 255)'
  assert_out 'c@h3: ok'
  assert_out 'deploy: 2 ok, 0 problems, 0 skipped, 1 failed'
  assert_out 'failed: b@h2'
}

# An unpushed local commit in the clone $1.
commit_on_target() { git -C "$1" -c user.email=t@t -c user.name=t commit -q --allow-empty -m local; }
origin_head() { git -C "$T/origin.git" rev-parse main; }

test_deploy_unpushed_commit_on_target_is_skipped() {
  deploy_env
  run_deploy home --deploy a@h1
  assert_rc 0
  local clone="$T/remote/a@h1/iac/dotfiles"
  commit_on_target "$clone"
  push_to_origin home/.extra
  run_deploy home --deploy a@h1
  assert_rc 0
  assert_out 'a@h1: skipped'
  [[ "$(git -C "$clone" log -1 --format=%s)" == local ]] || fail "local commit not kept"
}

test_deploy_dirty_clone_answer_no_skips() {
  deploy_env
  run_deploy home --deploy a@h1
  local clone="$T/remote/a@h1/iac/dotfiles"
  echo mod >>"$clone/home/.zshrc"
  ANSWER=n run_deploy home --deploy a@h1
  assert_rc 0
  assert_out 'home/.zshrc'
  assert_out 'a@h1: skipped (local changes kept)'
  grep -Fq mod "$clone/home/.zshrc" || fail "edit lost"
}

test_deploy_dirty_clone_answer_yes_resets() {
  deploy_env
  run_deploy home --deploy a@h1
  local clone="$T/remote/a@h1/iac/dotfiles"
  commit_on_target "$clone"
  echo mod >>"$clone/home/.zshrc"
  push_to_origin home/.extra
  ANSWER=y run_deploy home --deploy a@h1
  assert_rc 0
  assert_out 'a@h1: ok'
  assert_out 'uncommitted changes saved'
  assert_out 'dotfiles-before-deploy'
  [[ "$(git -C "$clone" rev-parse HEAD)" == "$(origin_head)" ]] || fail "not reset to origin"
  [[ -z "$(git -C "$clone" status --porcelain -uno)" ]] || fail "tree not clean"
  [[ -n "$(git -C "$clone" stash list)" ]] || fail "edit not stashed"
  local b
  b="$(git -C "$clone" branch --list 'dotfiles-before-deploy-*' --format='%(refname:short)')"
  [[ "$(git -C "$clone" log -1 --format=%s "$b")" == local ]] || fail "old HEAD not kept"
  [[ -L $T/remote/a@h1/.extra ]] || fail "new file not linked"
  # A second y with only an uncommitted edit must leave the earlier backup alone.
  echo mod2 >>"$clone/home/.zshrc"
  ANSWER=y run_deploy home --deploy a@h1
  assert_rc 0
  [[ "$(git -C "$clone" branch --list 'dotfiles-before-deploy-*' --format='%(refname:short)')" == "$b" ]] || fail "backup branches changed"
  [[ "$(git -C "$clone" log -1 --format=%s "$b")" == local ]] || fail "backup moved"
  [[ "$(git -C "$clone" stash list | wc -l)" -eq 2 ]] || fail "earlier stash lost"
}

test_deploy_skipped_target_does_not_stop_the_next() {
  deploy_env
  run_deploy home --deploy a@h1,b@h2
  echo mod >>"$T/remote/a@h1/iac/dotfiles/home/.zshrc"
  run_deploy home --deploy a@h1,b@h2
  assert_rc 0
  assert_out 'a@h1: skipped'
  assert_out 'b@h2: ok'
  assert_out 'deploy: 1 ok, 0 problems, 1 skipped, 0 failed'
}

test_deploy_answers_are_per_target() {
  deploy_env
  run_deploy home --deploy a@h1,b@h2
  echo mod >>"$T/remote/a@h1/iac/dotfiles/home/.zshrc"
  echo mod >>"$T/remote/b@h2/iac/dotfiles/home/.zshrc"
  ANSWER=$'n\ny' run_deploy home --deploy a@h1,b@h2
  assert_rc 0
  assert_out 'a@h1: skipped'
  assert_out 'b@h2: ok'
  [[ -n "$(git -C "$T/remote/a@h1/iac/dotfiles" status --porcelain -uno)" ]] || fail "a@h1 was reset"
  [[ -z "$(git -C "$T/remote/b@h2/iac/dotfiles" status --porcelain -uno)" ]] || fail "b@h2 not reset"
}

test_deploy_untracked_file_is_not_a_change() {
  deploy_env
  run_deploy home --deploy a@h1
  echo mine >"$T/remote/a@h1/iac/dotfiles/notes"
  run_deploy home --deploy a@h1
  assert_rc 0
  assert_out 'a@h1: ok'
  [[ -f $T/remote/a@h1/iac/dotfiles/notes ]] || fail "untracked file gone"
}

test_deploy_pi_settings_edit_is_kept_silently() {
  deploy_env
  run_deploy home --deploy a@h1
  local clone="$T/remote/a@h1/iac/dotfiles"
  echo '{"packages":["x"]}' >"$clone/agents/pi/settings.json"
  push_to_origin home/.extra
  run_deploy home --deploy a@h1
  assert_rc 0
  assert_out 'a@h1: ok'
  grep -Fq '"x"' "$clone/agents/pi/settings.json" || fail "pi edit lost"
  [[ -L $T/remote/a@h1/.extra ]] || fail "not updated"
}

test_deploy_pi_settings_changed_on_both_sides_asks() {
  deploy_env
  run_deploy home --deploy a@h1
  local clone="$T/remote/a@h1/iac/dotfiles"
  echo '{"packages":["x"]}' >"$clone/agents/pi/settings.json"
  push_to_origin agents/pi/settings.json
  run_deploy home --deploy a@h1
  assert_rc 0
  assert_out 'a@h1: skipped'
  ANSWER=y run_deploy home --deploy a@h1
  assert_rc 0
  assert_out 'a@h1: ok'
  [[ "$(cat "$clone/agents/pi/settings.json")" == x ]] || fail "not origin's file"
  [[ -n "$(git -C "$clone" stash list)" ]] || fail "edit not stashed"
}

test_deploy_reset_keeps_pi_settings_edit() {
  deploy_env
  run_deploy home --deploy a@h1
  local clone="$T/remote/a@h1/iac/dotfiles"
  commit_on_target "$clone"
  echo '{"packages":["x"]}' >"$clone/agents/pi/settings.json"
  push_to_origin home/.extra
  ANSWER=y run_deploy home --deploy a@h1
  assert_rc 0
  assert_out 'a@h1: ok'
  [[ "$(git -C "$clone" rev-parse HEAD)" == "$(origin_head)" ]] || fail "not reset to origin"
  grep -Fq '"x"' "$clone/agents/pi/settings.json" || fail "pi edit lost"
}

test_deploy_untracked_file_in_the_way_fails_safely() {
  deploy_env
  run_deploy home --deploy a@h1
  local clone="$T/remote/a@h1/iac/dotfiles"
  echo mine >"$clone/home/.extra"
  push_to_origin home/.extra
  run_deploy home --deploy a@h1
  assert_rc 1
  assert_out 'a@h1: failed'
  echo mod >>"$clone/home/.zshrc"
  ANSWER=y run_deploy home --deploy a@h1
  assert_rc 1
  assert_out 'a@h1: failed'
  [[ "$(cat "$clone/home/.extra")" == mine ]] || fail "untracked file overwritten"
  git -C "$clone" stash show -p | grep -Fq mod || fail "edit lost on failed reset"
}

test_deploy_check_skips_dirty_target_with_exit_2() {
  deploy_env
  run_deploy home --deploy a@h1
  echo mod >>"$T/remote/a@h1/iac/dotfiles/home/.zshrc"
  run_deploy home --check --deploy a@h1
  assert_rc 2
  assert_out 'a@h1: skipped'
}

test_deploy_check_after_overwrite_reports_problems() {
  deploy_env
  run_deploy home --deploy a@h1
  echo mod >>"$T/remote/a@h1/iac/dotfiles/home/.zshrc"
  rm "$T/remote/a@h1/.zshrc"
  echo plain >"$T/remote/a@h1/.zshrc"
  ANSWER=y run_deploy home --check --deploy a@h1
  assert_rc 2
  assert_out 'a@h1: problems'
  assert_out 'deploy: 0 ok, 1 problems, 0 skipped, 0 failed'
}

test_deploy_fetch_failure_fails_without_asking() {
  deploy_env
  run_deploy home --deploy a@h1
  local clone="$T/remote/a@h1/iac/dotfiles"
  echo mod >>"$clone/home/.zshrc"
  git -C "$clone" remote set-url origin "$T/gone.git"
  run_deploy home --deploy a@h1
  assert_rc 1
  assert_out 'a@h1: failed'
  grep -Fq "a@h1: skipped" "$T/out" && fail "skipped on a failed fetch"
  grep -Fq .zshrc "$T/out" && fail "listed changes on a failed fetch"
  return 0
}

test_deploy_no_upstream_fails_without_asking() {
  deploy_env
  run_deploy home --deploy a@h1
  git -C "$T/remote/a@h1/iac/dotfiles" branch --unset-upstream
  run_deploy home --deploy a@h1
  assert_rc 1
  assert_out 'no upstream branch'
  assert_out 'a@h1: failed'
  grep -Fq "a@h1: skipped" "$T/out" && fail "skipped without an upstream"
  return 0
}

test_deploy_check_problems() {
  deploy_env
  mkdir -p "$T/remote/a@h1"
  echo plain >"$T/remote/a@h1/.zshrc"
  run_deploy home --check --deploy a@h1
  assert_rc 2
  assert_out 'a@h1: problems'
  assert_out 'deploy: 0 ok, 1 problems, 0 skipped, 0 failed'
}

test_deploy_rejects_bad_targets() {
  deploy_env
  local bad
  for bad in '' 'a@h1,' 'meiwa' 'a b@h' '-oProxyCommand=x@h' ',a@h1' 'a@h1,,b@h2' $'a@h1\nb@h2'; do
    run_deploy home --deploy "$bad"
    assert_rc 1
    assert_out 'usage:'
  done
  run_deploy home --deploy
  assert_rc 1
  assert_out 'usage:'
  [[ ! -e $HOME/ssh.log ]] || fail "ssh called for a bad target"
}

test_deploy_repo_outside_home() {
  new_env
  run_setup home --deploy a@h1
  assert_rc 1
  assert_out 'not under'
  [[ ! -e $HOME/ssh.log ]] || fail "ssh called"
}

test_deploy_needs_origin() {
  deploy_env
  git -C "$LOCAL" remote remove origin
  run_deploy home --deploy a@h1
  assert_rc 1
  assert_out 'deploy: no origin remote'
  [[ ! -e $HOME/ssh.log ]] || fail "ssh called"
}

test_deploy_warns_about_unpushed_commits() {
  deploy_env
  git -C "$LOCAL" -c user.email=t@t -c user.name=t commit -q --allow-empty -m ahead
  run_deploy home --deploy a@h1
  assert_rc 0
  assert_out 'local commits not pushed'
  git -C "$LOCAL" branch --unset-upstream
  run_deploy home --deploy a@h1
  assert_rc 0
  grep -Fq 'not pushed' "$T/out" && fail "warned without an upstream"
  return 0
}

# --- deps -------------------------------------------------------------------

# deps_env: new_env plus stub brew/winget/curl/powershell in $T/depstub. Sets TPATH without
# $STUB (it has a claude stub) and without jq, so Windows' command -v fallback doesn't find it.
# Every stub logs "name args" to $HOME/deps.log.
deps_env() {
  new_env
  unset STUB_BREW_HAVE STUB_BREW_FAIL STUB_WINGET_HAVE STUB_WINGET_NOLIST
  make_tools_dir "$T/tools-nojq" jq
  local dstub="$T/depstub"
  mkdir -p "$dstub"
  cat >"$dstub/brew" <<'EOF'
#!/usr/bin/env bash
echo "${0##*/} $*" >>"$HOME/deps.log"
name="${!#}"
case "$1" in
  list) [[ " ${STUB_BREW_HAVE:-} " == *" $name "* ]] ;;
  install) [[ " ${STUB_BREW_FAIL:-} " != *" $name "* ]] ;;
esac
EOF
  cat >"$dstub/winget" <<'EOF'
#!/usr/bin/env bash
echo "${0##*/} $*" >>"$HOME/deps.log"
cmd="$1"
while (($#)); do [[ $1 == --id ]] && id="$2"; shift; done
installed=0
[[ " ${STUB_WINGET_HAVE:-} " == *" $id "* ]] && installed=1
if [[ -f $HOME/winget.installed ]]; then
  while read -r line; do [[ $line == "$id" ]] && installed=1; done <"$HOME/winget.installed"
fi
case "$cmd" in
  list) ((installed)) ;;
  install)
    [[ " ${STUB_WINGET_NOLIST:-} " == *" $id "* ]] || echo "$id" >>"$HOME/winget.installed"
    ;;
esac
EOF
  local n
  for n in curl powershell; do
    cat >"$dstub/$n" <<'EOF'
#!/usr/bin/env bash
echo "${0##*/} $*" >>"$HOME/deps.log"
EOF
  done
  chmod +x "$dstub"/*
  TPATH="$dstub:$T/tools-nojq"
}

# Fake claude and pi already installed outside PATH (the fallback locations).
deps_have_claude_and_pi() {
  mkdir -p "$HOME/.local/bin" "$HOME/.pi/agent/bin"
  printf '#!/bin/sh\n' >"$HOME/.local/bin/claude"
  printf '#!/bin/sh\n' >"$HOME/.pi/agent/bin/pi"
  chmod +x "$HOME/.local/bin/claude" "$HOME/.pi/agent/bin/pi"
}

test_deps_mac_installs_all() {
  deps_env
  OSTYPE=darwin23 run_setup deps
  assert_rc 0
  assert_out 'deps: 15 installed, 0 ok, 0 failed'
  grep -Fxq 'brew install bash' "$HOME/deps.log" || fail "no brew install bash: $(cat "$HOME/deps.log")"
  grep -Fxq 'brew install --cask --adopt ghostty' "$HOME/deps.log" || fail "no ghostty cask: $(cat "$HOME/deps.log")"
  grep -Fq 'claude.ai/install.sh' "$HOME/deps.log" || fail "claude not installed"
  [[ "$(tail -n 1 "$HOME/deps.log")" == *pi.dev/install.sh* ]] || fail "pi not installed last: $(cat "$HOME/deps.log")"
}

test_deps_mac_all_present_is_noop() {
  deps_env
  export STUB_BREW_HAVE="bash jq git fzf zoxide eza starship node uv wezterm ghostty zed font-jetbrains-mono-nerd-font"
  deps_have_claude_and_pi
  OSTYPE=darwin23 run_setup deps
  assert_rc 0
  assert_out 'deps: 0 installed, 15 ok, 0 failed'
  ! grep -Fq install "$HOME/deps.log" || fail "installed something: $(cat "$HOME/deps.log")"
}

test_deps_mac_failure_continues() {
  deps_env
  export STUB_BREW_FAIL=wezterm
  OSTYPE=darwin23 run_setup deps
  assert_rc 1
  assert_out 'wezterm: install failed'
  assert_out 'deps: 14 installed, 0 ok, 1 failed'
  grep -Fxq 'brew install --cask --adopt zed' "$HOME/deps.log" || fail "zed not tried after wezterm failed"
}

test_deps_mac_no_brew() {
  if [[ -x /opt/homebrew/bin/brew || -x /usr/local/bin/brew ]]; then
    echo "    skipped: a real brew exists on this host" >&2
    return 0
  fi
  deps_env
  rm "$T/depstub/brew"
  OSTYPE=darwin23 run_setup deps
  assert_rc 1
  assert_out 'Homebrew not found'
  ! grep -Fq curl "$HOME/deps.log" 2>/dev/null || fail "curl ran without brew"
}

test_deps_windows_installs_all() {
  deps_env
  OSTYPE=msys run_setup deps
  assert_rc 0
  assert_out 'deps: 12 installed, 0 ok, 0 failed'
  grep -Fq 'winget install -e --id wez.wezterm' "$HOME/deps.log" || fail "no wezterm install: $(cat "$HOME/deps.log")"
  ! grep -Fqi ghostty "$HOME/deps.log" || fail "ghostty has no Windows build"
  grep -Fq 'claude.ai/install.ps1' "$HOME/deps.log" || fail "claude not installed"
  [[ "$(tail -n 1 "$HOME/deps.log")" == powershell*pi.dev/install.ps1* ]] || fail "pi not installed last: $(cat "$HOME/deps.log")"
}

test_deps_windows_all_present_is_noop() {
  deps_env
  export STUB_WINGET_HAVE="jqlang.jq junegunn.fzf ajeetdsouza.zoxide eza-community.eza Starship.Starship OpenJS.NodeJS.LTS astral-sh.uv wez.wezterm ZedIndustries.Zed DEVCOM.JetBrainsMonoNerdFont"
  deps_have_claude_and_pi
  OSTYPE=msys run_setup deps
  assert_rc 0
  assert_out 'deps: 0 installed, 12 ok, 0 failed'
  ! grep -Fq 'winget install' "$HOME/deps.log" || fail "installed something: $(cat "$HOME/deps.log")"
}

test_deps_windows_unverified_install_fails() {
  deps_env
  export STUB_WINGET_NOLIST=wez.wezterm
  OSTYPE=msys run_setup deps
  assert_rc 1
  assert_out 'wezterm: install failed'
}

test_deps_linux_skips() {
  deps_env
  OSTYPE=linux-gnu run_setup deps
  assert_rc 0
  assert_out 'nixos repo'
  [[ ! -s $HOME/deps.log ]] || fail "ran something: $(cat "$HOME/deps.log")"
}

# A new Mac only has bash 3.2, which the bash-4 check below would reject.
test_deps_before_bash4_check() {
  local deps_line bash4_line
  # shellcheck disable=SC2016 # literal text of the dispatch line
  deps_line="$(grep -n 'if \[\[ ${1:-} == deps \]\]' "$SOURCE_REPO/setup.sh" | head -n 1 | cut -d: -f1)"
  bash4_line="$(grep -n 'BASH_VERSINFO' "$SOURCE_REPO/setup.sh" | head -n 1 | cut -d: -f1)"
  [[ -n $deps_line && -n $bash4_line ]] || fail "dispatch or bash-4 check not found"
  ((deps_line < bash4_line)) || fail "deps dispatch (line $deps_line) is after the bash-4 check (line $bash4_line)"
}

test_deps_rejects_flags() {
  new_env
  run_setup deps --check
  assert_rc 1
  assert_out "usage: setup.sh deps"
}

# set_marketplace_path NAME PATH: points the stub's NAME marketplace at PATH.
set_marketplace_path() {
  local tmp
  tmp=$(mktemp)
  jq --arg n "$1" --arg p "$2" 'map(if .name == $n then .path = $p else . end)' "$HOME/.stub/marketplaces.json" >"$tmp" && mv "$tmp" "$HOME/.stub/marketplaces.json"
  rm -f "$tmp"
}

test_marketplace_path_changed_readded() {
  settle
  set_marketplace_path dotfiles "$T/gone/claude"
  run_setup claude
  assert_rc 0
  assert_out 'marketplace dotfiles: re-pointed to'
  grep -Fxq "claude plugin marketplace add $REPOX/agents/claude" "$HOME/calls.log" || fail "no add call: $(cat "$HOME/calls.log")"
  ! grep -Fq 'claude plugin marketplace remove' "$HOME/calls.log" || fail "marketplace removed"
  ! grep -Fq 'claude plugin install' "$HOME/calls.log" || fail "plugin reinstalled: $(cat "$HOME/calls.log")"
  jq -e '.[] | select(.id == "html-lsp@dotfiles" and .enabled)' "$HOME/.stub/plugins.json" >/dev/null || fail "html-lsp not enabled"
  jq -e '.[] | select(.id == "tsubus-agent-skills@dotfiles" and .enabled)' "$HOME/.stub/plugins.json" >/dev/null || fail "tsubus-agent-skills not enabled"
}

test_marketplace_same_dir_other_spelling_ok() {
  settle
  set_marketplace_path dotfiles "$REPOX/agents/claude/."
  run_setup claude
  assert_rc 0
  assert_out 'marketplace dotfiles: ok'
  ! grep -Fq 'claude plugin marketplace add' "$HOME/calls.log" || fail "add called: $(cat "$HOME/calls.log")"
}

test_marketplace_path_changed_check() {
  settle
  set_marketplace_path dotfiles "$T/gone/claude"
  run_setup claude --check
  assert_rc 2
  assert_out "marketplace dotfiles: points at $T/gone/claude, want $REPOX/agents/claude"
  ! grep -Eq 'claude plugin marketplace (add|remove)' "$HOME/calls.log" || fail "check changed things: $(cat "$HOME/calls.log")"
}

test_marketplace_readd_ignored_left_alone() {
  settle
  set_marketplace_path dotfiles "$T/gone/claude"
  STUB_IGNORE_ADD=1 run_setup claude
  assert_rc 0
  assert_out "warning: marketplace dotfiles: still points at $T/gone/claude after add, want $REPOX/agents/claude; left alone"
  assert_out '1 left alone'
  run_setup claude --check
  assert_rc 2
  assert_out "marketplace dotfiles: points at $T/gone/claude"
}

test_old_repo_links_migrated() {
  new_env
  local dest src old
  while read -r dest src; do
    case "$src" in
      "$REPOX"/agents/*) old="$REPOX/${src#"$REPOX"/agents/}" ;;
      *) continue ;;
    esac
    mkdir -p "$(dirname "$dest")"
    ln -s "$old" "$dest"
  done < <(ALL_LINKS)
  run_setup all
  assert_rc 0
  while read -r dest src; do assert_link_to "$dest" "$src"; done < <(ALL_LINKS)
  assert_out 'warning: pi prune skipped'
  run_setup all
  assert_rc 0
  ! grep -Fq 'pi prune skipped' "$T/out" || fail "warning repeated: $(cat "$T/out")"
  assert_out '0 changed'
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
