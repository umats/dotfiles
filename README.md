# dotfiles

pi and Claude Code config. `setup.sh` links or copies it into `$HOME`, installs Claude
plugins, marketplaces and MCP servers, and prunes what this repo doesn't declare.

| Repo | Linked to |
|------|-----------|
| `pi/*.json`, `pi/AGENTS.md` | `~/.pi/agent/` (`web-search.json` → `~/.pi/`) |
| `claude/agents` | `~/.claude/` |
| `pi/AGENTS.md` | `~/.claude/CLAUDE.md` |

| Repo | Copied to (per user) |
|------|----------------------|
| `claude/settings.json` | `~/.claude/settings.json`, plus what bili and `claude plugin` add (its `ANTHROPIC_BASE_URL`/`DISABLE_AUTO_COMPACT` env, its hooks, `enabledPlugins`, `extraKnownMarketplaces`); those stay out of the repo |
| `claude/bili.json` | `~/.config/billion-context/billion-context.json`, with this user's port |

bili's proxy port is `claude.nativePort` in `claude/bili.json` (18790). Users
sharing a host need different ports: `BILI_PORTS` at the top of `setup.sh`
sets them (`umats` → 18791, `tsubu` on Windows → 18792).

`claude/mcp.json` lists the MCP servers, `setup.sh` (top) the marketplaces and
plugins. bili (billion-context) is installed at its latest version and updates
itself (`autoUpdate` in `claude/bili.json`).

| Memory | Where |
|--------|-------|
| Claude | Basic Memory MCP server (`uv tool install --managed-python basic-memory`, self-updating), notes in `~/basic-memory` |
| pi | `pi-memory`, `~/.pi/agent/memory` (not shared with Claude) |

Telemetry is off: Claude via `DISABLE_TELEMETRY`, `DISABLE_ERROR_REPORTING`
and `CLAUDE_CODE_DISABLE_FEEDBACK_SURVEY` in `claude/settings.json` `env`
(`DISABLE_TELEMETRY` also turns off feature flags, so Remote Control may be
unavailable); pi via `enableInstallTelemetry`/`enableAnalytics: false` in
`pi/settings.json`.

## Set up a system

Do this once on each machine, as each user who runs pi/Claude (`tsubus`, `umats`).

1. **Prerequisites.** `claude` and `pi` installed, plus `git`, `jq`, `npm`
   and `uv` on `PATH` (`setup.sh` stops if one is missing). On NixOS hosts
   `git`/`jq`/`uv` come from `base/core.nix` in `~/iac/nixos`, and the
   `roles/ai-cli` role provides the LSP servers the Claude LSP plugins use.
   `~/.local/bin` must be on your login `PATH` (bili and basic-memory are
   installed there); `setup.sh` warns if it isn't.
2. **Clone to `~/iac/dotfiles`.** (`claude/mcp.json` has an absolute
   `/home/tsubus/...` path for the rea server.)
   ```bash
   git clone git@gitlab.com:tsubus-root/misc/dotfiles.git ~/iac/dotfiles
   cd ~/iac/dotfiles
   ```
3. **Close every pi and Claude Code session** of this user (`pgrep -u "$USER" -a claude; pgrep -u "$USER" -af '/pi( |$)'`).
   Running sessions rewrite `~/.claude.json` and keep loaded extensions.
   Run the rest from a plain terminal.
4. **Check first:**
   ```bash
   ./setup.sh --check    # exit 0 clean, 2 problems found
   ```
   It changes nothing, except when a linked file was replaced by a plain file,
   or `~/.claude/settings.json` differs from the repo (bili and plugin entries
   aside): then it shows the diff and asks `[a]dopt into repo / [r]estore / [s]kip`.
   `s` defers. Adopt copies the local file over the repo file (for settings
   without bili/plugin entries; the old version stays in git; review before
   committing). Restore moves the local file to `*.bak-<timestamp>` and puts
   the repo version back. After a `git pull` the difference is usually the
   pulled change: skip and apply.
   Read the list. Everything reported as `not in repo (setup.sh removes it)`
   will be removed on the next step: plugins, marketplaces, MCP servers, pi
   packages, `~/.mcp.json`, and files under `~/.claude/{skills,commands,hooks,rules,output-styles}`
   and `~/.pi/agent/{extensions,skills,prompts}`. If you want to keep something,
   add it to the repo first.
5. **Apply:**
   ```bash
   ./setup.sh            # or: ./setup.sh pi | ./setup.sh claude
   ```
   Apply never asks: a linked file replaced by a plain file, or a local edit
   to `~/.claude/settings.json`, is shown as a diff, moved to
   `*.bak-<timestamp>` and replaced by the repo version (adopting is only
   offered by `--check`). Edit settings in the repo, not in `~/.claude`.
   The old `myagentmemory` npm global is not pruned by `setup.sh`; remove it by
   hand: `npm rm -g --prefix ~/.local myagentmemory`.
   Removed items are saved, never deleted, in the `pruned:` dir it prints
   (`~/.local/state/dotfiles-setup/pruned-<timestamp>`). It holds a copy of
   `~/.claude.json` with tokens; delete it once you don't need it.
6. **Log in to Claude** if needed (`claude`, then `/login`), and check it answers:
   ```bash
   claude -p --output-format json 'Reply ok' | jq -c '{r:.result, m:(.modelUsage|keys)}'
   ```
7. **Verify:** `./setup.sh --check` exits 0 and `git status` is clean.
   (A checkout set up before settings were copies has bili's edits in
   `claude/settings.json`: run `git checkout claude/settings.json claude/bili.json`
   after the apply.)

## Windows

`setup.sh` also runs on Windows 11 from Git Bash (Claude Code runs its hooks
there too). The steps above apply, with these differences:

- **Symlinks** need Developer Mode (Settings > System > Advanced > For
  developers), or a Git Bash run as administrator. `setup.sh` sets
  `MSYS=winsymlinks:nativestrict`, so `ln -s` fails instead of silently copying,
  and it stops early if it can't create a link (`--check` reports it).
- **Prerequisites:** `winget install jqlang.jq` (open a new shell after it).
  `setup.sh` calls `jq -b` because jq.exe writes CRLF otherwise. `git`, `npm` and
  `uv` come from their Windows installers. Git for Windows sets `core.autocrlf=true`, so
  `.gitattributes` forces LF checkouts. Clone after that file exists (or re-check
  out), or bash chokes on `setup.sh`.
- **bili** is installed with npm prefix `~/.local/bin` (npm on Windows puts the
  shims in the prefix itself, not in `bin/`). There is no systemd, so no
  `bili-proxy` service: bili's SessionStart hook spawns the proxy itself
  (`attachExternal` only matters when a daemon is already listening).
- **MCP:** servers with `"command": "npx"` are registered as `cmd /c npx ...`.
  `rea`'s jadx jar path is the Linux one, so its jadx tools are unavailable.
- **herdr hook:** the SessionStart hook in `claude/settings.json` runs
  `herdr-agent-state.ps1` on Windows (`$OSTYPE` msys/cygwin) and the `.sh` elsewhere.
- The LSP plugins install, but their language servers aren't provided
  (no `roles/ai-cli`), so they stay idle until you put the servers on `PATH`.

## Update

```bash
cd ~/iac/dotfiles && git pull
./setup.sh --check    # read what it will change or remove
./setup.sh
```

After applying, a second `./setup.sh` run prints `0 changed`.

## Tests

```bash
bash test/setup_test.sh
shellcheck setup.sh test/setup_test.sh
```
