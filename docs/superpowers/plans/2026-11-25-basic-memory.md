# Basic Memory replaces myagentmemory (Claude Code)

**Goal:** Claude Code's memory MCP server becomes Basic Memory (basicmachines-co/basic-memory, ~4.7k stars, AGPL-3.0, stdio MCP, no daemon), always at the latest version. `myagentmemory` (`agent-memory serve --mcp` over `~/.pi/agent/memory`) is removed from the repo. pi is unchanged (keeps `pi-memory` and `~/.pi/agent/memory`); Claude and pi no longer share memory (user's choice). Old markdown memory is not imported.

**User decisions (2026-11-25):** Claude only; keep old files, no import; no background service (rohitg00/agentmemory rejected because it needs a server daemon); Basic Memory chosen over the official `server-memory` and Claude's built-in auto memory.

**Verified on meiwa (throwaway `UV_TOOL_DIR`/`HOME`):** `uv tool install basic-memory` (1.0.0, no `--prerelease` needed) with the nix Python fails at `mcp` start (greenlet: `libstdc++.so.6` not found). With `--managed-python` (uv's Python, runs via nix-ld) `basic-memory mcp` starts, lists 12 `bm_*` tools, `bm_write` creates `~/basic-memory/<dir>/<title>.md`, `bm_search` finds it. First search downloads the fastembed model from Hugging Face. `uv` is in `nixos/modules/nixos/base/core.nix` (all hosts).

**Latest version:** checked in the 1.0.0 wheel: `basic-memory mcp` starts a silent background thread `run_auto_update` that runs `uv tool upgrade basic-memory --prerelease=allow` for `uv tool` installs (24 h interval, `auto_update` in `~/.basic-memory/config.json`). `uv tool upgrade` upgrades inside the existing venv, so the managed Python stays (re-checked in Task 3). `BASIC_MEMORY_NO_PROMOS=1` disables both promos and the Umami analytics (`cli/analytics.py` `_analytics_disabled`). setup.sh installs it only when `basic-memory` is missing (same as bili).

**Not included:** the Basic Memory Claude plugin (`basic-memory@basicmachines-co`: SessionStart briefing + PreCompact checkpoint hooks running `uv run --script`, 4 commands). It adds a 45 s SessionStart hook to every session and pi bridge turn; MCP alone gives the memory tools. Can be added later as a declared plugin.

**Branch:** `feat/claude-config`. TDD with the existing stubs, `bash test/setup_test.sh`, shellcheck.

## Task 4: switch to Basic Memory

- `claude/mcp.json`: remove `agentmemory`; add
  `"basic-memory": {"type": "stdio", "command": "basic-memory", "args": ["mcp"], "env": {"BASIC_MEMORY_NO_PROMOS": "1"}}` (`BASIC_MEMORY_NO_PROMOS=1` turns off promos and its anonymous telemetry).
- `setup.sh`:
  - drop `AGENTMEMORY_PACKAGE` and its install block in `install_tools`;
  - add: if `claude/mcp.json` has `basic-memory` and `basic-memory` isn't on PATH → `uv tool install --managed-python basic-memory </dev/null || die "uv tool install of basic-memory failed"`, count a change, print `basic-memory: installed`; then `command -v basic-memory >/dev/null || die "basic-memory not on PATH after install (see uv tool dir --bin)"` (a non-default uv bin dir would otherwise reinstall every run). uv's tool bin dir defaults to `~/.local/bin`, already prepended to PATH by setup.sh;
  - `((do_claude && !check)) && required+=(uv)` next to the existing `required+=(claude npm git)` line, so `--check` works without uv;
  - `--check`: if `claude/mcp.json` has `basic-memory` and the command isn't on PATH → `extra_problem "basic-memory" "not installed (run setup.sh claude)"`;
  - PATH warning text: `bili and basic-memory`.
  - The old user-scope MCP entry `agentmemory` becomes undeclared and is pruned by Task 1's code (saved in the pruned `.claude.json` copy). The `myagentmemory` npm global in `~/.local` is not pruned by setup.sh (it doesn't manage `~/.local` globals); Task 3 removes it by hand: `npm rm -g --prefix ~/.local myagentmemory`.
- `test/setup_test.sh`: `uv` stub (`uv tool install --managed-python basic-memory` → creates `$HOME/.local/bin/basic-memory`, logs the call; `STUB_UV_FAIL=1` → exit 1); remove the `myagentmemory`/`agent-memory` stub parts; `uv` is a stub in `$STUB` only, **not** in `TOOL_NAMES` (that would link the real uv); the no-uv tests `rm "$STUB/uv"`; `STUB_UV_FAIL` added to the `unset` line in `new_env`. The default fixture `mcp.json` gains `"basic-memory": {"command": "basic-memory", "args": ["mcp"]}`, so update: `test_prune_user_mcp` (`bili,rea` → `basic-memory,bili,rea`), and add `uv` to the call-prefix regexes in `test_second_run_is_noop` and `test_pi_only_touches_pi`. Tests:
  - apply installs basic-memory exactly once (exact calls.log line incl. `--managed-python`); second run doesn't call `uv`;
  - `--check` without `uv` on PATH works; apply without `uv` fails before any change;
  - `STUB_UV_FAIL=1` → apply dies, nothing after the install step changed;
  - `--check` with `basic-memory` missing → exit 2 with `not installed`;
  - an existing user MCP `agentmemory` is pruned; `basic-memory` is registered from `claude/mcp.json` like other servers.
- Docs: spec (`agentmemory` bullet at ~149, the shared-memory statement at ~17, and lines ~194/205), the older plan's agentmemory lines (`plans/2026-11-25-claude-setup.md` ~201/208/213), README (`bili and basic-memory`, memory row, prerequisites mention uv, Task 3 note about `npm rm -g --prefix ~/.local myagentmemory`), Task 3 of the prune plan.
- Task 3 additions: confirm `~/.basic-memory/config.json` `auto_update` and that the tool venv still uses uv's managed Python after an upgrade; start two `basic-memory mcp` processes, write from both, search works with no "database is locked".
