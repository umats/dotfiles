# Per-user Claude config (settings.json, bili.json) — plan

## Problem
`setup.sh` symlinks `~/.claude/settings.json` → `claude/settings.json` and
`~/.config/billion-context/billion-context.json` → `claude/bili.json`.
Tools write through the settings link on every host:
- `bili plugin install claude`: `env.ANTHROPIC_BASE_URL` (`http://127.0.0.1:<port>/bili/https://api.anthropic.com`),
  `env.DISABLE_AUTO_COMPACT`, a `hooks.SessionStart` and a `hooks.SubagentStart` entry whose command is
  `node <home>/.local/lib/node_modules/billion-context/dist/…js` (user-specific path).
- `claude plugin install/enable/marketplace add`: `enabledPlugins`, `extraKnownMarketplaces` (with `<home>/iac/dotfiles/claude` path), key reordering.
So every checkout is dirty with machine/user-specific content. Also two users on one host
(meiwa: tsubus, umats) can't share bili's `nativePort` 18790; umats needs 18791.

## Goal (user decision)
setup.sh stops linking those two files and writes plain per-user copies, so bili/CLI
additions stay out of git; the repo holds the per-user port (umats → 18791, everyone else 18790).
After deploy, no checkout is dirty.

## Design

### Ownership of settings.json keys
"Machine-owned" parts (written by bili/claude CLI, never compared, never written to the repo):
- `env.ANTHROPIC_BASE_URL`, `env.DISABLE_AUTO_COMPACT`
- hook entries (elements of `hooks.<event>[]`) where any `.hooks[].command` contains `billion-context/`
- `enabledPlugins`, `extraKnownMarketplaces` (setup.sh's PLUGINS/MARKETPLACES arrays are the source of truth)

One jq library string in setup.sh:
- `strip`: remove machine-owned parts, then drop every `hooks.<event>` array that is empty, `hooks` if it is `{}`, and `env` if it is `{}`. Applied identically to both sides of every comparison (live and repo).
- machine hook entry test: `any(.hooks[]?; (.command? // "") | tostring | contains("billion-context/"))`.
- `machine`: extract machine-owned parts.
- `machine.env` = `(.env // {}) | with_entries(select(.key == "ANTHROPIC_BASE_URL" or .key == "DISABLE_AUTO_COMPACT"))` (never null values).
- desired file = `repo | strip`, then: `.env += machine.env` only if machine.env is non-empty; `enabledPlugins`/`extraKnownMarketplaces` set only if the live file has them; machine hook entries appended to their event arrays. Never writes `null`.
- hook handling only touches `hooks.<event>` values that are arrays, and entries whose `.hooks` is an array (other shapes pass through untouched, so odd fixtures/files don't crash jq).
- compare = `jq -S strip` of live vs repo.

### `settings_file` (replaces the link for claude/settings.json)
States of `~/.claude/settings.json`:
- missing → apply: write desired (machine parts empty), changed. check: problem "missing (setup.sh writes it)".
- symlink (any target; migration from the old setup) → apply: read machine parts through the link if it resolves and parses, `rm` the link (never write through it), write desired, changed. Repo file is not touched. check: problem "is a link (setup.sh converts it to a copy)", no prompt.
- plain but not valid JSON → treated as "differs" with no machine parts (apply: backup + write; check: problem, diff of raw files, no adopt).
- plain, `strip(live) == strip(repo)` → ok.
- plain, differs:
  - apply: print diff of stripped repo vs stripped live, back up live (`backup`), write desired (keeping live machine parts), changed.
  - check: print the same diff, prompt `[a]dopt into repo / [r]estore / [s]kip` (same as link_check):
    adopt = repo file must be git-clean (as `adopt`), write `strip(live)` (jq-formatted) into repo; restore = backup + write desired; skip = problem.
    The prompt text says: after a `git pull` the difference is usually the pulled change — answer `s` and apply.
Writes go through a temp file + `mv` in the same dir.

### `bili_file` (replaces the link for claude/bili.json)
`declare -A BILI_PORTS=([umats]=18791)` at the top of setup.sh (user=port; default = repo value 18790).
Port computed once (`bili_port`) from desired values in both modes: BILI_PORTS entry for `$USER` (set by login and `sudo -u -H`; `id -un` fallback, `id` added to test TOOL_NAMES, `USER` set in `new_env`), else repo `.claude.nativePort`, else 18790.
desired = repo bili.json with `.claude.nativePort = bili_port`.
Writes `mkdir -p` the config dir. States: missing/symlink → write, changed (check: problem); plain equal (jq -S) → ok; plain differs → apply: diff, backup, write; check: problem + diff (no adopt: generated file).

### bili_ready
Also require the port: settings `.env.ANTHROPIC_BASE_URL` starts with `http://127.0.0.1:<port>/`
and `~/.claude.json` `.mcpServers.bili.env.BILI_MCP_PROXY == "http://127.0.0.1:<port>"`, port = `bili_port` (desired value, not the live file — same in --check). Not ready → `bili plugin install claude` (rewrites both). Verified values: tsubus `~/.claude.json` `.mcpServers.bili.env = {"BILI_MCP_PROXY":"http://127.0.0.1:18790"}`, umats `{"BILI_MCP_PROXY":"http://127.0.0.1:18791"}`; settings `ANTHROPIC_BASE_URL` = `http://127.0.0.1:<port>/bili/https://api.anthropic.com`.
--check reports a port mismatch as "bili: not set up".

### Removed
`adopt_replaced_settings` (no link left for a writer to replace) and its call.
Prune of hook refs keeps reading `~/.claude/settings.json` (now a plain file) — unchanged.

### Tests (test/setup_test.sh)
- fixtures: repo `claude/settings.json` = `{"env":{"DISABLE_TELEMETRY":"1"}}`, `claude/bili.json` = `{"claude":{"nativePort":18790}}`.
- stub bili reads the port from the bili config and writes `http://127.0.0.1:$port/bili/https://api.anthropic.com` and `mcpServers.bili={command:"bili",env:{BILI_MCP_PROXY:"http://127.0.0.1:$port"}}`, plus a SessionStart hook entry with `billion-context/dist/x.js` (managed-block replace, no duplicates).
- stub `claude plugin install/enable` sets `.enabledPlugins[$id]=true` in `$HOME/.claude/settings.json`.
- fresh home: repo env key survives, bili env present, second run `0 changed`.
- hook tests at :774/:788 use string hooks — keep passing (pass-through) or switch to array form.
- ALL_LINKS: drop settings.json and bili.json; new assertions that both are plain files.
- update `test_real_file_backed_up`/backup-collision tests that used settings.json (use agents or CLAUDE.md, or adapt to the new plain-differs path).
- replace `test_bili_replacing_link_is_adopted` with: after apply, repo `claude/settings.json` unchanged (`git status` clean) while live has bili env.
- migration: live is a link to repo whose content has bili parts → after apply live is plain, keeps bili parts, repo bytes unchanged.
- user edit (`theme` change) in live: --check reports problem; apply backs up and restores repo value but keeps bili env; ANSWER=a adopts stripped live into repo (no bili keys in repo).
- per-user port: `USER=umats` → bili.json nativePort 18791; settings with BASE_URL on 18790 → bili reinstalled. Stub bili writes port from config and `mcpServers.bili.env.BILI_MCP_PROXY`.
- second run no-op still holds.
- invalid-JSON live settings: apply backs up + writes; `--check` on a symlinked settings.json: problem, no prompt; `--check` with only a port mismatch: "bili: not set up", exit 2.

### README (also: step 2 absolute-path note → only the marketplace `$REPO/claude` path ties the location; "as the user (`tsubus`)" → each user incl. umats; note that apply reverts local edits to settings.json (Orca/Claude `/model` etc.) with a backup, keep them via `--check` → `a`; `claude_file_kept` comment at `setup.sh:613` ("writer may have replaced the link") reworded)
Table: settings.json and bili.json are "copied to" (per user), machine parts explained in one line;
per-user port via `BILI_PORTS`; remove step-7 "commit settings.json changes" advice; step 4/5 text about plain files for these two.

### Rollout (after push)
Close the user's pi/Claude sessions first where possible (README step 3); on meiwa tsubus this session itself runs under bili, as in the earlier rollout (acceptable: setup only rewrites settings, bili reinstall is skipped when the port matches).
HEAD `claude/settings.json` has no machine parts (checked: keys effortLevel, env (3 telemetry keys), hooks, model, permissions, statusLine, theme), and strip(dirty tsubus working copy) == strip(HEAD).
Per host/user (meiwa tsubus, meiwa umats, nankatsu tsubus): `git pull --ff-only` (the commit doesn't touch claude/*.json, so dirty copies are fine; no stash),
run `./setup.sh` (migration reads machine parts through the still-dirty link), then compare `jq -S strip` of the dirty working copy vs `jq -S strip` of `git show HEAD:claude/settings.json` — if equal `git checkout claude/settings.json`, else stop and ask; `claude/bili.json` is always checked out (umats' local 18791 now comes from BILI_PORTS);
`./setup.sh --check` → 0 problems, `git status` clean, `claude -p "Reply ok"` works. Old nankatsu stash is left alone.
umats on meiwa: restart its open claude afterwards (port change already in effect).
Validation: `bash test/setup_test.sh`, `shellcheck setup.sh test/setup_test.sh`.
