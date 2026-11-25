# setup.sh prune: remove what the repo doesn't declare — Plan

**Goal:** `setup.sh` makes the machine match the repo in both directions. `--check` reports anything installed that the repo doesn't declare (exit 2, no change). `setup.sh [pi|claude|all]` removes it. Requested by the user after nankatsu turned up a stray `code-review-graph` MCP server (`~/.mcp.json`) and 12 undeclared pi npm packages.

**Decision:** code-review-graph is not added to the repo (per-repo `.code-review-graph/` dirs and install-time hooks/skills/rules edits, 30 MCP tools in every session, overlaps the LSP plugins and the explore agent; README's own grep-baseline gain is 6.65x and called outdated). It is pruned like any other extra.

**Scope note:** the user asked to remove "any" undeclared plugins/extensions/MCP servers; user-written skills/commands/rules/prompts dirs are included because they are loaded the same way. Nothing is deleted (moved to the pruned dir), and Task 3 reviews the `--check` list with the user before each first apply.

**Branch:** `feat/claude-config` (unmerged, pushed). Same TDD style as Task 4: stubbed `claude`/`npm`, fake HOME, `bash test/setup_test.sh`, shellcheck.

## What counts as declared

| Kind | Declared by | Always kept |
|---|---|---|
| Claude plugins (scope `user` only) | `PLUGINS` | ids ending `@builtin` (ship with Claude Code) |
| Claude marketplaces | `MARKETPLACES` | — |
| Claude MCP, user scope (`~/.claude.json` `.mcpServers`) | keys of `claude/mcp.json` | `bili` (bili registers it itself) |
| Claude MCP, local scope (`~/.claude.json` `.projects[P].mcpServers`) | nothing | — |
| `~/.mcp.json` (project-scope file in HOME, applies to every dir under ~) | nothing | — |
| `~/.claude/{skills,commands,hooks,rules,output-styles}/*` | nothing in repo | `KEEP_FILES` globs: `skills/synced` (claude.ai skill sync), `skills/orca-*`, `skills/orchestration` (Orca), `commands/acp-cache.md` (bili), `hooks/herdr-agent-state.sh` (herdr); plus any `hooks/*` file whose `~/.claude/hooks/<f>` path appears in repo `claude/settings.json` |
| pi npm packages (`~/.pi/agent/npm/package.json` `.dependencies`) | `npm:` entries of `pi/settings.json` `.packages` (strings or `{source}` objects; strip a trailing `@version`, keep a leading `@scope/`) | if any `npm:` entry isn't `[@scope/]name[@version]` (e.g. `npm:github:u/r`, a tarball, a path), npm pruning is skipped with a warning |
| pi git packages: clone roots under `~/.pi/agent/git/` = dirs containing `.git`, found top-down and **not descending below the first clone root** (`find … -exec test -e '{}/.git' \; -print -prune`), so submodules/nested repos inside a clone are never candidates | `git:<host>/<path>` entries of `pi/settings.json` `.packages`, trailing `@ref` and `.git` stripped | parents of a declared clone are never moved; if any `.packages` entry is neither `npm:` nor `git:<host>/<path>` (e.g. `https://…`, `git:git@…`), git pruning is skipped with a warning |
| `~/.pi/agent/{extensions,skills,prompts}/*` | nothing in repo | `KEEP_FILES` globs: `extensions/herdr-agent-state.ts`, `extensions/orca-*.ts` |

Hidden entries (`.*`) in those dirs are ignored. If one of those container dirs — or `~/.pi/agent/git`, `~/.pi/agent/npm` — is itself a symlink (shared with another agent), print `warning: <dir> is a link, left alone` and skip it. Project-scope plugins/MCP inside repos (`<repo>/.claude/`, `<repo>/.mcp.json`) belong to those repos and are never touched.

## How removal works

- **Nothing is lost.** Before the first Claude CLI removal of a run, `~/.claude.json`, `~/.claude/plugins/installed_plugins.json` and `~/.claude/plugins/known_marketplaces.json` (those that exist) are copied once into `<pruned>` at their `$HOME`-relative paths (`cp`, then `cmp`, mode 600 — `.claude.json` holds tokens; failure → `die` before anything is removed). Before removing a marketplace, its clone `~/.claude/plugins/marketplaces/<name>` (if it exists) is copied into `<pruned>` (`cp -a || die`); a `directory`-source marketplace's own dir is not touched by `marketplace remove` (verified with claude 2.1.332 in a throwaway `CLAUDE_CONFIG_DIR`). Before `npm uninstall`, `node_modules/<pkg>` is **copied** (`mkdir -p` the parent incl. `@scope/`, then `cp -a … || die`, not moved) into `<pruned>/.pi/agent/npm/node_modules/<pkg>` if it exists; if absent, the copy is skipped (no `die`). Plugins are uninstalled with `--keep-data`, after copying `~/.claude/plugins/cache/<mkt>/<plugin>` (if it exists) into `<pruned>` (`cp -a || die`). Before the first `npm uninstall`, `~/.pi/agent/npm/package.json` and `package-lock.json` (if present) are copied once into `<pruned>`. The apply summary prints the pruned dir and notes it holds a token-bearing `.claude.json` copy to delete once no longer needed.
- **Pruned dir** `<pruned>` = `~/.local/state/dotfiles-setup/pruned-<YYYYmmdd-HHMMSS>[-N]`: created lazily on the first prune action of an apply run (never in `--check` or a no-op run), with `mkdir` (not `-p` for the leaf; `-N` suffix like `backup_path` if it exists), mode 700; created before any removal, so a creation failure `die`s with nothing removed. Its path is held in a global set in the main shell (never inside `$(...)`), so one run makes at most one pruned dir. Base dir honours `XDG_STATE_HOME` (`${XDG_STATE_HOME:-$HOME/.local/state}/dotfiles-setup`).
- CLI-managed things use the CLI: `claude plugin uninstall --keep-data ID`, `claude plugin marketplace remove NAME`, `claude mcp remove --scope user NAME`, local scope `(cd P && claude mcp remove --scope local NAME)` (if P no longer exists: print a `warning: ... left alone` line in both modes, like the dangling-link warning; not a problem, not a change — `~/.claude.json` is never edited directly), `npm uninstall --prefix ~/.pi/agent/npm PKG...`. Every call gets `</dev/null`.
- **Failed or ineffective removal doesn't abort and doesn't lie:** each CLI removal runs as `if ! cmd; then warning; fi`, then the state is re-read (plugin list / marketplace list / `~/.claude.json` / package.json); if the item is still there → `warning: <item>: removal had no effect, left alone` (not counted as a change; counted in a `left` counter shown in the apply summary `N changed, M ok, K left alone`), else `extra_done`. After a plugin uninstall, the id's non-user entries in `installed_plugins.json` must be unchanged; otherwise warn.
- Marketplaces: an undeclared marketplace is removed only if no installed plugin has an id ending `@<name>`. Installed = every entry of `~/.claude/plugins/installed_plugins.json` (v2: `.plugins[id][] | .scope, .projectPath` — covers all projects, not just the cwd; absent file = none) plus `claude plugin list --json`. **Apply** reads both fresh right before each marketplace removal, after the plugin uninstalls, with no exclusions — so a plugin whose uninstall failed keeps its marketplace. **`--check`** (nothing uninstalled) treats only the `scope=="user"` entries of the ids it reports as extras as gone (other-scope entries still count), so a marketplace used only by extras is reported as an extra too. Otherwise `warning: marketplace <name> still used by <ids>, left alone`.
- All prune CLI calls run from a neutral cwd (`cd /`), except local-scope MCP removal (`cd P`). The plugin re-check is `select(.scope=="user" and .id==$id)`; a user-scope id also installed at another scope is still uninstalled once and re-checked.
- Limits (documented, not handled): a local-scope MCP entry whose `.projects` key `claude mcp remove` can't map back stays "left alone" each run; a plugin auto-installed as a dependency of a declared plugin would be pruned and may be reinstalled (Task 3 review catches today's state).
- pi prune is skipped with a warning in apply mode when `~/.pi/agent/settings.json` was not already a correct link before `link_pi` (a plain file may list packages the user just installed).
- Prerequisites: `find` is added to `required`; `npm` is also required for the `pi` part when not `--check` (checked before any change, like the claude part).
- Files and dirs (`~/.mcp.json`, entries of the dirs above, pi git clone dirs) are **moved**, never deleted, to `<pruned>/<path relative to $HOME>`, via `mv -n` with the same post-move verification as `backup()`; failure → `die`. Not next to the original: a `foo.bak-*` beside it would still load as a skill/extension and would itself be an extra next run.
- Order: prune runs after installs, links and plugin/marketplace adds, before `adopt_replaced_settings`. Marketplace removal after plugin uninstall (removing a marketplace drops its plugins). pi prune runs in the `pi` part, Claude prune in the `claude` part. Run only with no Claude or pi session of this user open (running sessions rewrite `~/.claude.json` and hold loaded extensions).
- Output: `--check` → `extra_problem "<kind> <name>" "not in repo (setup.sh removes it)"`; apply → `extra_done "<kind> <name>" "removed"` / `"moved to <path>"`. Each removal counts as a change, so the second run prints `0 changed`.
- `--check` never removes (same `elif ((check))` guard as the add paths).

## Tasks

### Task 1: Claude prune (TDD)
- Stub: `claude plugin uninstall --keep-data ID` (drop from plugins.json and the `scope=="user"` entry from `installed_plugins.json`; `STUB_IGNORE_REMOVE=1` makes every remove a no-op that exits 0), `claude plugin marketplace remove NAME` (drop from marketplaces.json), `claude mcp remove --scope user|local NAME` (drop from `.mcpServers` / `.projects[$PWD].mcpServers`); `claude plugin list --json` fixture already has `@builtin` entries.
- Tests (each: `--check` first → exit 2, extra reported, calls.log has no remove/uninstall; then apply → removed; then `--check` → exit 0):
  - extra user plugin `foo@claude-plugins-official` uninstalled with `--keep-data` (exact calls.log line); `@builtin` ones untouched; a `scope:"project"` undeclared plugin never uninstalled
  - extra marketplace `x` removed; but kept with a warning when a project-scope plugin `bar@x` is installed
  - before the first removal `<pruned>/.claude.json` equals the original `~/.claude.json` (`cmp`), mode 600
  - `--check` and a no-op second run create no `pruned-*` dir
  - marketplace `x` whose only plugin is an undeclared user-scope `foo@x`: `--check` reports both as extras (no "still used" warning); apply removes both
  - `STUB_IGNORE_REMOVE=1`: apply prints `removal had no effect`, exits 0, summary shows `left alone`, doesn't count a change; the final `--check` here expects exit 2
  - `STUB_IGNORE_UNINSTALL=1` (only `plugin uninstall` is a no-op), marketplace `x` whose only plugin is undeclared `foo@x`: apply keeps `x` with the "still used" warning, calls.log has no `marketplace remove x`
  - git-source marketplace with a clone dir under `~/.claude/plugins/marketplaces/x`: clone copied into `<pruned>` before removal
  - one `all` run pruning several kinds (plugin, MCP, skill, npm, git clone) creates exactly one `pruned-*` dir
  - unwritable pruned dir: apply `die`s, original file still in place
  - `~/.claude/skills` as a symlink to a dir: entries untouched, warning printed
  - plugin `foo@x` installed at user and project scope: uninstalled once, project entry still in `installed_plugins.json`, `x` kept with warning
  - plugin cache dir copied into `<pruned>` before uninstall
  - a `hooks/new.sh` referenced in repo `claude/settings.json` kept
  - extra user MCP `code-review-graph` removed; `bili` kept
  - local-scope MCP under an existing project dir removed; under a missing dir: warning printed, `--check` still exit 0 if nothing else, entry untouched
  - `~/.mcp.json` moved to the pruned dir with identical contents
  - `~/.claude/skills/foo` moved; `skills/synced`, `skills/orca-cli`, `commands/acp-cache.md`, `hooks/herdr-agent-state.sh` kept
  - second run after prune: `0 changed`, no backups; `test_second_run_is_noop`'s regex gains `uninstall`
  - any tool the implementation needs beyond `TOOL_NAMES` (`test/setup_test.sh:8`) is added there
- Update the `setup.sh` header comment to mention pruning.
- Implement in `claude_extras` (or a new `claude_prune` called right after it).

### Task 2: pi prune (TDD)
- Stub: `npm uninstall --prefix DIR PKG...` (drop deps from DIR/package.json, rm node_modules/PKG).
- `find` and `test` added to `TOOL_NAMES` if used.
- Fixture: `new_env` writes a real JSON `pi/settings.json` (`{"packages":[...]}`) instead of the placeholder text, so `jq` works in every existing test.
- Tests: undeclared npm dep's dir copied to the pruned dir then uninstalled; a dep listed in package.json with no `node_modules` dir is uninstalled without `die`; an undeclared scoped `@s/p` copied to `<pruned>/.pi/agent/npm/node_modules/@s/p`; an `npm:github:u/r` entry → npm pruning skipped with a warning; `setup.sh pi --check` works without npm on PATH; `STUB_NPM_FAIL=1` apply → warning, then a normal apply succeeds; declared ones (incl. scoped `@x/y`, `npm:pkg@1.2.3` and `npm:@x/y@1.2.3`) kept; `setup.sh pi` without npm on PATH fails before any change; undeclared git clone `git/github.com/a/b` moved, declared `git:github.com/obra/superpowers@v1` and a nested `git:gitlab.com/g/sub/r` kept even when its parent `gitlab.com/g/sub` also has its own `.git` (parents of declared clones never moved); a nested repo `git/github.com/obra/superpowers/sub/.git` inside the declared clone kept; an `https://…` package entry → git pruning skipped with a warning; `extensions/foo.ts` moved, `orca-x.ts` and `herdr-agent-state.ts` kept; `--check` exit 2 without changes; `setup.sh claude` doesn't touch pi things; npm `package.json` copied into `<pruned>`; `~/.pi/agent/settings.json` as a plain file before apply → relinked, pi prune skipped with a warning.
- Implement as `pi_prune` called after `link_pi`.

### Task 3: Real run
- In a plain terminal with no Claude/pi session of tsubus open, on meiwa and nankatsu: `./setup.sh --check` (review the extras list with the user before applying), then `./setup.sh all`, then `--check` exit 0. Expected on nankatsu: `~/.mcp.json` moved, 12 npm packages uninstalled (dirs in the pruned dir), clone `git/github.com/DietrichGebert/<repo>` moved; pruned dir path printed for the user. Expected on meiwa: nothing. The old user MCP `agentmemory` is pruned too (Basic Memory plan, Task 4); remove the `myagentmemory` npm global by hand (`npm rm -g --prefix ~/.local myagentmemory`). Also: confirm `~/.basic-memory/config.json` `auto_update` and that the tool venv still uses uv's managed Python after an upgrade; start two `basic-memory mcp` processes, write from both, search works with no "database is locked".

## Review notes
- Round 2 P2 "refuse to run while Claude/pi sessions are open": not implemented as a guard. A session rewriting `~/.claude.json` can only re-add a removed MCP entry (no data loss; the next run removes it again), and pgrep-based detection would also match other users' or unrelated processes. Task 3 runs from a plain terminal instead.
