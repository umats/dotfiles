# dotfiles

pi and Claude Code config. `setup.sh` links it into `$HOME`, installs Claude
plugins, marketplaces and MCP servers, and prunes what this repo doesn't declare.

| Repo | Linked to |
|------|-----------|
| `pi/*.json`, `pi/AGENTS.md` | `~/.pi/agent/` (`web-search.json` → `~/.pi/`) |
| `claude/settings.json`, `claude/agents` | `~/.claude/` |
| `pi/AGENTS.md` | `~/.claude/CLAUDE.md` |
| `claude/bili.json` | `~/.config/billion-context/billion-context.json` |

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

Do this once on each machine, as the user who runs pi/Claude (`tsubus`).

1. **Prerequisites.** `claude` and `pi` installed, plus `git`, `jq`, `npm`
   and `uv` on `PATH` (`setup.sh` stops if one is missing). On NixOS hosts
   `git`/`jq`/`uv` come from `base/core.nix` in `~/iac/nixos`, and the
   `roles/ai-cli` role provides the LSP servers the Claude LSP plugins use.
   `~/.local/bin` must be on your login `PATH` (bili and basic-memory are
   installed there); `setup.sh` warns if it isn't.
2. **Clone to `~/iac/dotfiles`.** `claude/settings.json` uses absolute
   `/home/tsubus/...` paths, so keep this location.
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
   It changes nothing, except when a linked file was replaced by a plain file:
   then it shows the diff and asks `[a]dopt into repo / [r]estore link / [s]kip`.
   `s` defers. Adopt copies the local file over the repo file (its old version
   stays in git; review before committing). Restore moves the local file to
   `*.bak-<timestamp>` and relinks.
   Read the list. Everything reported as `not in repo (setup.sh removes it)`
   will be removed on the next step: plugins, marketplaces, MCP servers, pi
   packages, `~/.mcp.json`, and files under `~/.claude/{skills,commands,hooks,rules,output-styles}`
   and `~/.pi/agent/{extensions,skills,prompts}`. If you want to keep something,
   add it to the repo first.
5. **Apply:**
   ```bash
   ./setup.sh            # or: ./setup.sh pi | ./setup.sh claude
   ```
   Apply never asks: a linked file replaced by a plain file is shown as a
   diff, moved to `*.bak-<timestamp>` and relinked (adopting is only offered
   by `--check`).
   The old `myagentmemory` npm global is not pruned by `setup.sh`; remove it by
   hand: `npm rm -g --prefix ~/.local myagentmemory`.
   Removed items are saved, never deleted, in the `pruned:` dir it prints
   (`~/.local/state/dotfiles-setup/pruned-<timestamp>`). It holds a copy of
   `~/.claude.json` with tokens; delete it once you don't need it.
6. **Log in to Claude** if needed (`claude`, then `/login`), and check it answers:
   ```bash
   claude -p --output-format json 'Reply ok' | jq -c '{r:.result, m:(.modelUsage|keys)}'
   ```
7. **Verify:** `./setup.sh --check` exits 0. If `git status` shows changes to
   `claude/settings.json` (bili or the plugin installs write to it), review,
   commit and push them so the other machines get the same file.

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
