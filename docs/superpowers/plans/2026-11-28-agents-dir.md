# Move pi/ and claude/ under agents/

**Goal:** the repo root becomes `agents/ home/ setup.sh test/ docs/ ...`. `pi/` turns into
`agents/pi/` and `claude/` into `agents/claude/`. No behaviour change; machines that
already ran setup.sh migrate on their next `./setup.sh`.

## Steps

0. Work in a separate git worktree (`../dotfiles-agents`, branch `agents-dir`; copy this plan
   in; it is untracked on main). Never run `./setup.sh` without `--check` from the worktree, since that
   would link ~/.claude, ~/.pi and the marketplace to it. Land it in the live `~/iac/dotfiles` this way:
   close pi/Claude sessions, run `git status --short --ignored pi claude` (and stash a pi edit), merge,
   then run `./setup.sh` (all parts) from a plain terminal right away, then `./setup.sh --check`, which must show 0 problems.
1. `mkdir agents && git mv pi agents/pi && git mv claude agents/claude`.
2. **setup.sh:** every `$REPO/pi` becomes `$REPO/agents/pi` and every `$REPO/claude` becomes
   `$REPO/agents/claude`, plus the comments and messages that name `pi/…` / `claude/…`
   (listed by `grep -nE '(REPO/|[ `"(])(pi|claude)/' setup.sh`). That covers:
   - the MARKETPLACES entry `"dotfiles|$REPO/agents/claude"`
   - the deploy spec, which excludes `agents/pi/settings.json` in both places
3. **Marketplace path migration** (setup.sh marketplace loop, ~line 861):
   - Rule: when the wanted source is a local path (starts with `/`) and the listed entry
     with that name has a `.path` that is not the same directory (`[[ ! $path -ef $source ]]`,
     which compares file identity, handles trailing slashes, and is expected (not verified) to handle Windows `C:\\...` paths;
     if `windows` is set, run `path=$(cygpath -u "$path")` first,
     and a removed old dir counts as different):
     - check mode: `extra_problem "marketplace $name" "points at $path, want $source"`
     - otherwise: `claude plugin marketplace add "$source"`, then
       `extra_done "marketplace $name" "re-pointed to $source"`; then list again, and if the path
       still isn't `-ef`, call `extra_problem` (to catch a CLI that refuses to re-point or silently keeps the old path)
   - Verified in a throwaway CLAUDE_CONFIG_DIR: `add` over an existing name re-points it in
     place ("now points at dir:…; plugins already installed from it now update from the new
     source"). Installed plugins stay, so **no `remove`**, no uninstall, and no data loss.
     Re-adding the same path is a no-op with rc 0.
   - Name-only matching stays for github sources. The plugin loop stays after this loop.
4. **Old links:** `link_apply` already replaces symlinks that point at the wrong
   target, so `~/.pi/agent/*`, `~/.claude/agents` and `~/.claude/CLAUDE.md` move to the new
   paths without extra code. Verify this with a test.
5. **test/setup_test.sh:**
   - fixtures build `$REPOX/agents/pi` and `$REPOX/agents/claude`
   - path strings in the asserts, clones and pushes (`agents/pi/settings.json`, incl. `$clone/pi/settings.json` ~1623-1659)
   - the `claude plugin marketplace add` stub records `{name, source:"directory", path:$s}`
     when `$s` starts with `/`, replacing any entry with the same name
   - new tests:
     - `test_marketplace_path_changed_readded` seeds `dotfiles` with
       a path that doesn't exist, runs, and expects an add call, no remove call,
       "re-pointed" in the output. plugins.json is seeded with both @dotfiles plugins enabled,
       and the test expects no `plugin install` call for them
     - `test_marketplace_same_dir_other_spelling_ok` seeds the path with a trailing `/.`
       and expects ok with no add call
     - `test_marketplace_path_changed_check` expects a problem and no calls
     - `test_old_repo_links_migrated` seeds `~/.pi/agent/AGENTS.md` pointing at
       `$REPOX/pi/AGENTS.md` (dangling) plus `settings.json`,
       `~/.claude/agents` and `~/.claude/CLAUDE.md` (-> `$REPOX/pi/AGENTS.md`) the same way, expects links into `agents/`, and asserts the one-time
       "pi prune skipped" warning; then runs setup again and expects no such warning
       and `0 changed`
6. **README.md:** update the `claude/…` and `pi/…` paths. Old docs/superpowers plans and specs
   are history and stay as they are.
7. Check `git grep -nE '(^|[^.A-Za-z0-9_/-])(pi|claude)/' -- setup.sh test README.md` and
   `git grep -nE '[^.]/(pi|claude)(/|"|$)' -- setup.sh test` for leftovers (inspect each hit), then run
   shellcheck and the full test suite.

## Risks / one-time effects (also add these to the README update steps)

- **Pulling with a pi edit in `pi/settings.json`:** pi writes through its link, so a
  plain pull aborts with "local changes would be overwritten". Fix:
  `git stash && git pull && git stash pop`, which puts the edit at `agents/pi/settings.json`.
- **Between the pull and setup:** the `~/.pi/agent/*` links, `~/.claude/agents`,
  `~/.claude/CLAUDE.md` and the `dotfiles` marketplace point at paths that are gone.
  Close pi/Claude sessions, pull, and run `./setup.sh` (all parts; `home` or `pi` alone, also via
  `--deploy`, leaves links dangling) right away.
- **First run after the move:** pi pruning is skipped once ("pi prune skipped: … was
  not a link"), because the settings link was dangling. The next run prunes normally.
- **Deploy to a target still on the old HEAD:** the diff includes the rename, so the
  settings.json exception doesn't apply and a local pi edit asks y/N. On y the edit goes
  to the stash, which is not re-applied; `git stash pop` on the target lands it at
  `agents/pi/settings.json`. The existing deploy-prompt tests cover the mechanism. No new
  test, since the rename only matters once.
- **`--deploy --check` with this commit** fast-forwards targets and only checks, so the
  links and marketplace on those targets stay dangling. Deploy this commit without `--check`.
- **Untracked files** in `pi/` or `claude/` (for example an agent created in Claude under
  `claude/agents/`) keep the old dir and stop loading. Before pulling, check
  `git status --short --ignored pi claude` and move anything there under `agents/`.
- **Windows is unverified:** claude.exe may store `C:\...` as `.path`. Expect `-ef` to
  handle it, and run `./setup.sh --check` on the Windows host after the move; `marketplace dotfiles`
  and the link lines must be ok.
