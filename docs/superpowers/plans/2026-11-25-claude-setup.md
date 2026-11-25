# Claude Code config in dotfiles — Implementation Plan

> **For agentic workers:** REQUIRED SUB-SKILL: Use superpowers:subagent-driven-development (recommended) or superpowers:executing-plans to implement this plan task-by-task. Steps use checkbox (`- [ ]`) syntax for tracking.

**Goal:** Version Claude Code's config in `dotfiles/claude/` and add `setup.sh` that links pi's and Claude's configs into `$HOME`.

**Architecture:** Plain files in the repo, symlinked into `$HOME` by one idempotent bash script. Things Claude keeps in `~/.claude.json` (MCP servers) and its plugin store are applied through the `claude` CLI, never linked. Plugin installs write their entries through the `settings.json` symlink into the repo file (verified on 2.1.332).

**Tech Stack:** bash, jq, Claude Code 2.1.332 CLI (`claude plugin …`, `claude mcp …`, `claude agents`), npm, billion-context 0.1.216, myagentmemory 0.6.1.

**Spec:** `docs/superpowers/specs/2026-11-25-claude-setup-design.md`

## Global Constraints

- Work on branch `feat/claude-config` in `~/iac/dotfiles`. Until merged, `~` links point into this branch: checking out another branch in `~/iac/dotfiles` changes live config (say so in the final report).
- No push, MR, or merge without the user's OK. Commits per task only as agreed at execution start.
- Never commit secrets: no `.credentials.json`, `~/.claude.json`, tokens. Run `grep -E -i '(token|secret|password|api[_-]?key)"?\s*[:=]'` on every staged JSON before commit.
- Never delete a user file: anything real in the way moves to `<path>.bak-<YYYYmmdd-HHMMSS>`. Wrong or dangling symlinks may be replaced (they aren't user data).
- `~/.claude.json` is never linked or edited by hand: only `claude mcp …` and bili's installer write it. Reading it with `jq` is allowed (never print it).
- Don't touch `~/.claude/skills/` (Orca) or `~/.claude/hooks/` (herdr).
- Fork mode stays on: no `CLAUDE_CODE_FORK_SUBAGENT` anywhere.
- Main conversation: `"model": "opus"`, `"effortLevel": "medium"`.
- Language servers come from NixOS; install none.
- npm global installs use `--prefix "$HOME/.local"` (the default prefix is the read-only nix store); `"$HOME/.local/bin"` must be on PATH (setup.sh prepends it for its own run and warns if the login PATH lacks it).
- Task 6 Steps 1–4 are a **handoff to the user**: the agent running this plan is itself a Claude Code or pi session (it can't close itself, writes `~/.claude.json`, and would start routing through bili mid-run). The agent prints the exact commands, the user runs them in a plain terminal with no Claude/pi sessions open (`pgrep -ax pi; pgrep -a claude` empty — pi sets its process title to `pi`; Orca and herdr closed or idle, since they also rewrite `settings.json`), and the agent resumes at Step 5 in a fresh session.

## Decisions taken while planning (user-confirmed or flagged)

- **bili native mode, pi included (user, 2026-11-25):** bili's managed block (`env.ANTHROPIC_BASE_URL`, `DISABLE_AUTO_COMPACT`, SessionStart/SubagentStart hooks) lands in the linked `~/.claude/settings.json`. pi's `claude-bridge` loads user settings (`settingSources: ["user"]`), so **pi's bridged turns also go through bili**; pi fails while the proxy is down. Known cost: `/remote-control` disappears while bili routes traffic (bili #4693). Recorded in the spec.
- **pi bridge MCP strict (user):** `pi/claude-bridge.json`'s `.provider.strictMcpConfig` goes from `false` to `true` (the bridge reads only `provider.*`), so MCP servers in `~/.claude.json` (rea, agentmemory, bili) don't load inside pi turns. Plugin hooks (superpowers, ponytail bootstrap) probably still fire in pi turns; the bridge has no switch for that. Task 6 checks it and reports.
- **Plugins from `claude-plugins-official`** (GitHub `anthropics/claude-plugins-official`), not the claude.ai-synced `anthropic-plugin-directory`: it has all 9 needed plugins and doesn't depend on account-bound features bili may disable.
- **tsubus-agent-skills** comes from npm (`{"source":"npm","package":"tsubus-agent-skills"}`) as a second plugin in the `dotfiles` marketplace. The git tree lacks 6 gitignored skills imported at pack time, so a git source won't do. No change in the tsubus-agent-skills repo.
- **chrome-devtools:** plugin `chrome-devtools-mcp@claude-plugins-official`, not an `mcp.json` entry.
- **context7:** no plugin; the claude.ai connector provides it (Task 6 checks it survives bili; if not, add `context7@claude-plugins-official` to setup.sh's plugin list and rerun, so new machines get it too).
- **bili self-update on** (`"autoUpdate": true` in `bili.json`; changed from off at the user's request, see the spec). The advisory watcher (`advisoryCheck`, default on) stays on: it only force-moves out of known-broken versions, which we want. setup.sh installs bili only when `bili` is missing (it never downgrades such a move); Task 6 reports `bili --version`.
- **bili port pinned** (`"claude": {"nativePort": 18790}` in `bili.json`; free on meiwa as of 2026-11-25): bili's SessionStart hook re-pins `ANTHROPIC_BASE_URL` to the live port each session, so without a fixed port every port change would show up as a repo diff.
- **Order in setup.sh:** npm installs first (no config change), then links, then `bili plugin install claude` writing through the link, then MCP/marketplaces/plugins, then adopt any link a writer replaced. A failed npm install leaves `$HOME` unchanged.

## Review Focus

1. Real file at a link target (today's `~/.claude/settings.json`): moved to `.bak-<ts>` byte-for-byte, then linked. → `real_file_backed_up`.
2. Second run: no backups, no installs, exit 0, `0 changed`. → `second_run_is_noop`.
3. A link replaced by a plain file: `--check` shows the diff and asks; EOF/no tty changes nothing; adopt/restore work. → `check_*` tests.
4. Missing prerequisite or failing npm install: fails before any link. → `missing_tool_fails_early`, `npm_failure_links_nothing`.
5. bili rewriting settings.json by rename during setup: adopted into the repo. → `bili_replacing_link_is_adopted`.

---

### Task 1: Subagent definitions and AGENTS.md routing

**Files:**
- Create: `claude/agents/explore.md`, `claude/agents/worker.md`, `claude/agents/reviewer.md`, `claude/agents/researcher.md`
- Modify: `pi/AGENTS.md` (section "Subagents and dual blind review")

Frontmatter (exact; every file also has a one-line `description`, which Claude uses to load the agent and pick it):

| file | name | model | effort | tools | description |
|---|---|---|---|---|---|
| explore.md | explore | haiku | low | `Read, Grep, Glob, Bash` | Fast read-only codebase search: finds files, symbols and usages and returns file:line paths. |
| worker.md | worker | sonnet | high | (omit: all tools) | Implements a planned task or brief: smallest complete change, runs the narrowest test, reports what changed. |
| reviewer.md | reviewer | opus | high | `Read, Grep, Glob, Bash, WebSearch, WebFetch` | Independent read-only review of a plan, diff or claim; returns P0/P1/P2 findings and a verdict. |
| researcher.md | researcher | sonnet | medium | `WebSearch, WebFetch, Read, Write` | Web research brief with a source for every claim. |

Bodies: adapt from `~/.pi/agent/npm/node_modules/pi-subagents/agents/{scout,worker,reviewer,researcher,evidence-auditor}.md`; drop pi-only tool names (`contact_supervisor`, `subagent`, `codemode`, `fff_*`, `output:` handoffs). Required content:
- explore: includes the line "If asked exactly `Which agent are you?`, reply only `dotfiles-explore`."; read-only, never edits; depth quick/medium/thorough as asked; returns `file:line` paths.
- worker: follow the brief/plan exactly; smallest complete change; run the narrowest test; report changed files, tests run with results, and what wasn't verified; never commit or push unless the brief says so.
- reviewer: blind (never look for or ask about other reviews); read-only, no edits even via Bash; findings P0/P1/P2 each with `file:line` and why; also checks factual/research claims against sources; last lines: what wasn't verified, then `VERDICT: APPROVE` or `VERDICT: BLOCK`.
- researcher: short brief; every claim has a source URL; says when sources disagree or are missing.

- [ ] **Step 1:** Write the 4 files.
- [ ] **Step 2:** Add to `pi/AGENTS.md` under "Subagents and dual blind review", verbatim:
  ```
  - Implementation subagents (including superpowers' implementer) use the `worker` subagent; don't pass a model or effort.
  - Reviews use the `reviewer` subagent; don't pass a model.
  ```
- [ ] **Step 3: Verify the agents load from the repo and override the built-in Explore** (project scope, no change to `~`):
  ```bash
  T=$(mktemp -d); mkdir -p "$T/.claude"; ln -s ~/iac/dotfiles/claude/agents "$T/.claude/agents"; cd "$T"
  claude -p --agent explore --max-turns 1 'Which agent are you?'   # expect dotfiles-explore (proves the override of the built-in Explore)
  for a in explore worker reviewer researcher; do
    claude -p --agent "$a" --max-turns 1 --output-format json 'Reply with the single word ok.' | jq -c --arg a "$a" '{a:$a, m:(.modelUsage|keys), r:.result}'
  done; cd - >/dev/null; rm -rf "$T"
  ```
  Expected: `m` **contains** explore → `claude-haiku-5-5`, worker/researcher → `claude-sonnet-5-5`, reviewer → `claude-opus-5-5` (other entries such as background Haiku calls are fine); each `r` starts with `ok` (reviewer appends its verdict lines). (`claude agents --json` lists running sessions, not definitions; don't use it.) If Haiku rejects `effort: low` (error, or a warning in `claude --debug`), remove the field from explore.md and note it.
- [ ] **Step 4:** Commit (if agreed): `claude: subagents; AGENTS.md routes implement/review to worker/reviewer`.

### Task 2: Local `dotfiles` marketplace (html-lsp, tsubus-agent-skills)

**Files:**
- Create: `claude/.claude-plugin/marketplace.json`, `claude/plugins/html-lsp/.claude-plugin/plugin.json`

**Produces:** marketplace `dotfiles` (directory source `<repo>/claude`), plugin ids `html-lsp@dotfiles`, `tsubus-agent-skills@dotfiles`.

marketplace.json: `name: "dotfiles"`, `owner: {"name": "tsubus"}`, `description`, `plugins`:
- `{"name": "html-lsp", "source": "./plugins/html-lsp", "description": "HTML language server"}`
- `{"name": "tsubus-agent-skills", "source": {"source": "npm", "package": "tsubus-agent-skills"}, "description": "tsubus agent skills (Go, Cobra/Viper, Wails, …)"}`

plugin.json: `name: "html-lsp"`, `version: "1.0.0"`, `description`, `author: {"name": "tsubus"}`, `lspServers: {"html": {"command": "vscode-html-language-server", "args": ["--stdio"], "extensionToLanguage": {".html": "html", ".htm": "html"}}}` (same shape as the official gopls-lsp).

- [ ] **Step 1:** Write both files.
- [ ] **Step 2:** `claude plugin validate ~/iac/dotfiles/claude` and `claude plugin validate ~/iac/dotfiles/claude/plugins/html-lsp` → both `✔ Validation passed`. `npm view tsubus-agent-skills version` → a version (package exists). The npm package has no `.claude-plugin/plugin.json`; if Task 6 Step 6 shows its skills don't load, add `"strict": false` to its marketplace entry and rerun.
- [ ] **Step 3:** Commit (if agreed).

### Task 3: agentmemory compatibility gate

**Files:** none in the repo (test on a copy; the real memory dir must stay byte-identical).

- [ ] **Step 1:** `npm install -g --prefix "$HOME/.local" myagentmemory@0.6.1`; `agent-memory --help` works. Confirm from the installed package's README/source that the memory dir is set by `AGENT_MEMORY_DIR` (and note its default). If no such variable exists, stop: gate fails.
- [ ] **Step 2:** Pause memory writes for this task (the executor makes no memory_write calls; ask the user to keep other pi sessions idle). `find ~/.pi/agent/memory -type f -exec sha256sum {} + | sort > /tmp/mem.before`.
- [ ] **Step 3:** `C=$(mktemp -d); cp -a ~/.pi/agent/memory/. "$C/"; O=$(mktemp -d); cp -a "$C/." "$O/"`; `H=$(mktemp -d)`; run every command below with `env HOME="$H" AGENT_MEMORY_DIR="$C"` (one fake HOME for the whole task; confirm the `context`/`search`/write subcommand names in Step 1's help output):
  - `agent-memory context` output contains a line from `MEMORY.md` and from `daily/2026-11-25.md`.
  - `agent-memory search "lobstarr"` finds the 2026-11-25 daily entry.
  - write one daily entry and one scratchpad item via the CLI, and one more entry through the MCP server (`agent-memory serve --mcp`, driven by a JSON-RPC `initialize` + `tools/call` on stdin, or by `npx @modelcontextprotocol/inspector --cli` if simpler), since Claude writes through MCP; then `diff -r "$O" "$C"`: only appended lines in existing files; new files (indexes, DBs) listed and judged harmless; scratchpad item is `- [ ] …`; entry headers match pi-memory's format (`<!-- YYYY-MM-DD HH:MM:SS [id] -->`, `daily/YYYY-MM-DD.md`; reference: pi-memory's writer/parser in `~/.pi/agent/npm/node_modules/pi-memory/`).
- [ ] **Step 4:** Recompute the checksum list → identical to `/tmp/mem.before` (if a file differs, check that the change came from another session, not from agentmemory, before failing the gate).
- [ ] **Step 5: Gate.** Pass → Task 5 registers it. Fail → don't register; report the diff to the user. (Concurrent writes by pi-memory and agentmemory are not tested; both append, which is the accepted risk.)
- [ ] **Step 6:** `rm -rf "$C" "$O"`.

### Task 4: setup.sh with tests

**Files:**
- Create: `setup.sh` (executable), `test/setup_test.sh` (executable), `.gitignore` (`*.bak-*`, `*.bili-bak`)

**Produces:** `setup.sh [pi|claude|all] [--check]`, default `all`. Exit 0 = success / clean check; 1 = error; 2 = `--check` found problems.

Behaviour:
- `REPO="$(dirname "$(readlink -f "${BASH_SOURCE[0]}")")"`. `set -euo pipefail`; quote every path. `PATH="$HOME/.local/bin:$PATH"` for the run.
- **Prereqs** (all checked before the first change, error names the tool): `jq`, `readlink`; claude part also `claude`, `npm`.
- **Phase 1 — installs (claude part, no config change):** (superseded: setup.sh now installs the latest bili, and Basic Memory via `uv` instead of myagentmemory; see `2026-11-25-basic-memory.md`) `npm install -g --prefix "$HOME/.local" billion-context@0.1.216` only if `bili` is not on PATH; `myagentmemory@0.6.1` only if `claude/mcp.json` has `agentmemory` and `agent-memory` is not on PATH. Any failure → exit 1, nothing linked.
- **Phase 2 — links** (`link SRC DEST`, using `ln -sfn`):
  - correct link → ok (no-op);
  - wrong or dangling link → replace;
  - real file/dir → if it is a file, print `diff -u SRC DEST` (with a pointer to `--check`); then `mv -n` to `DEST.bak-$(date +%Y%m%d-%H%M%S)` (append `-N` if that name exists; fail if the move didn't happen), then link;
  - creates parent dirs.
  Link table:
  - pi: `~/.pi/agent/{AGENTS.md,claude-bridge.json,context-roll.json,mcp.json,model-aliases.json,pi-vcc-config.json,settings.json}` → `pi/<same>`; `~/.pi/web-search.json` → `pi/web-search.json`.
  - claude: `~/.claude/settings.json` → `claude/settings.json`; `~/.claude/agents` → `claude/agents`; `~/.claude/CLAUDE.md` → `pi/AGENTS.md`; `${XDG_CONFIG_HOME:-$HOME/.config}/billion-context/billion-context.json` → `claude/bili.json`.
  - `~/.pi/agent/agents` dangling link (known leftover): reported as a warning only; never counts as a problem, never touched.
- **Phase 3 — claude extras**, each skipped when already in place:
  - bili: skip if `jq -e '.env.ANTHROPIC_BASE_URL' ~/.claude/settings.json` succeeds **and** `jq -e '.mcpServers.bili' ~/.claude.json` succeeds (no `claude mcp get`: it may health-check and start servers); else `bili plugin install claude </dev/null`.
  - MCP: for each key in `claude/mcp.json` (`{name: config}`; strings starting with `~/` expanded to `$HOME/` with jq): desired = expanded config; current = `jq -c --arg n NAME '.mcpServers[$n] // empty' ~/.claude.json`. Equal (`jq -S` normalised; compare only the keys present in the desired config, since add-json may add defaults such as `type`) → skip; different → `claude mcp remove --scope user NAME` then add; missing → `claude mcp add-json --scope user NAME "$json"`.
  - marketplaces: skip if `claude plugin marketplace list --json | jq -e --arg n NAME 'any(.[]; .name==$n)'`; else `claude plugin marketplace add`: `anthropics/claude-plugins-official`, `DietrichGebert/ponytail`, `$REPO/claude`.
  - plugins: skip if the id is in `claude plugin list --json`'s installed ids; else `claude plugin install --scope user ID`: `superpowers@claude-plugins-official`, `ponytail@ponytail`, `chrome-devtools-mcp@claude-plugins-official`, `{gopls,typescript,pyright,jdtls,csharp,php}-lsp@claude-plugins-official`, `html-lsp@dotfiles`, `tsubus-agent-skills@dotfiles`.
- **Phase 4 — adopt:** if `~/.claude/settings.json` is no longer a link (a writer replaced it by rename): print `diff -u`, copy the file over `claude/settings.json`, relink, print `~/.claude/settings.json: adopted external changes into repo` (counts as changed).
- **`--check`:** changes nothing except on an explicit answer. Per link: ok / missing / wrong target / dangling / replaced by plain file. For a replaced file: `diff -u`, then `read -r -p "[a]dopt into repo / [r]estore link / [s]kip: "`; EOF or no tty → skip. Adopt = copy file over repo src, relink; refused (with a message) if `git -C "$REPO" diff --quiet -- SRC` fails, so uncommitted repo edits are never overwritten. Restore = move file to `.bak-<ts>`, relink. Also checks MCP/marketplaces/plugins/bili with the same predicates (reports only). Exit 2 if anything is not ok (except the known dangling `~/.pi/agent/agents`).
- Every printed line starts with the dest path or item; last line `N changed, M ok` (or `N problems, M ok` in check mode).

Tests (`test/setup_test.sh`, plain bash, one function per test, runner prints PASS/FAIL per test and exits non-zero on any FAIL):
- Isolation: each test gets `HOME=$(mktemp -d)`, unsets every `XDG_*` variable and `CLAUDE_CONFIG_DIR`, and a **fully built `PATH`**: the stub dir plus a tools dir of symlinks to only the system tools setup.sh needs (`bash jq readlink dirname basename mktemp date ln mv cp rm mkdir cat diff grep sed printf env`, resolved once from the outer PATH). The real `~/.local/bin` (real `claude`, `bili`, `agent-memory`) is never on the test PATH. Each test also gets a fake repo (copy of `setup.sh` + stub files at every src path incl. `claude/mcp.json` with one entry `{"rea":{"command":"~/bin/rea"}}`), and a fresh stub bin dir first in PATH.
- Stubs `claude`, `npm`, `bili`, `agent-memory` append argv to `$HOME/calls.log` and keep state in `$HOME/.stub/`: `mcp get`/`add-json`/`remove` (writes `.mcpServers` into a fake `~/.claude.json`), `plugin marketplace list/add`, `plugin list --json`/`install`; `npm install` creates the `bili`/`agent-memory` stubs in `$HOME/.local/bin`; `bili plugin install claude` adds `env.ANTHROPIC_BASE_URL` to `~/.claude/settings.json` (through the link, via `jq … > tmp && cat tmp > file`) and registers MCP `bili`. Env `STUB_NPM_FAIL=1` makes npm exit 1; `STUB_BILI_RENAME=1` makes bili write by `mv tmp settings.json` (replaces the link).
- `missing_tool_fails_early` uses the same tools dir minus `jq`.
- Known gap: stubs store MCP JSON as given, so add-json normalisation is only caught by Task 6 Step 4.

- [ ] **Step 0:** Capture the real JSON shapes once as fixtures (`test/fixtures/`): `claude plugin list --json`, `claude plugin marketplace list --json`, and the key path of a user MCP entry (`jq '.mcpServers|keys' ~/.claude.json` — keys only, never values). Stubs answer in those shapes. Extend the tools allow-list with whatever the implementation needs (`cmp`, `sort`, `chmod`, `git`, `script`).
- [ ] **Step 1: Write the failing tests:**
  - `fresh_home_links_all`: after `setup.sh all`, every dest resolves (`readlink -f`) to its src; MCP `rea` registered with `command` = `$HOME/bin/rea`.
  - `real_file_backed_up`: pre-create `~/.claude/settings.json` = `{"x":1}`; after run a `settings.json.bak-*` exists with exactly that content (`cmp`), dest is a link, output contains a diff.
  - `backup_name_collision`: pre-create the dest as a real file and a `.bak-<ts>` for the current second (stub `date` returns a fixed value); after run both the old backup and the new one (`-N` suffix) exist with their own content.
  - `link_to_dir_replaced`: pre-create `~/.claude/agents` as a link to some other dir; after run it links to `claude/agents` and nothing was created inside the old target.
  - `second_run_is_noop`: run twice; second run creates no `.bak-*`, adds no `install`/`add`/`add-json`/`remove` lines to `calls.log`, prints `0 changed`.
  - `npm_failure_links_nothing`: `STUB_NPM_FAIL=1`; exit 1; no links under `$HOME`.
  - `bili_replacing_link_is_adopted`: `STUB_BILI_RENAME=1`; after run `~/.claude/settings.json` is a link and the repo's `claude/settings.json` contains `ANTHROPIC_BASE_URL`.
  - `mcp_changed_config_reapplied`: after setup, change `rea`'s command in repo `mcp.json`; rerun → `remove` then `add-json` logged; fake `~/.claude.json` has the new command.
  - `check_clean_exits_0`: after setup, `--check </dev/null` exits 0, even with a dangling `~/.pi/agent/agents` link present (warning printed).
  - `check_detects_replaced_link`: after setup, replace one link with a plain file; `--check </dev/null` exits 2, prints the dest and a diff; file is still plain.
  - `check_adopt`: same, answer `a` (via `script -qc` or a `SETUP_ANSWER` env read only when stdin isn't a tty — pick whichever keeps the script simplest) → repo src now has the file's content, dest is a link.
  - `check_adopt_refuses_dirty_src`: same as `check_adopt` but the repo src has an uncommitted change (fake repo is a git repo) → src unchanged, message printed.
  - `real_dir_backed_up`: pre-create `~/.claude/agents` as a real dir with a file; after run it's in `agents.bak-*`, dest is a link.
  - `new_machine_no_claude_json`: no `~/.claude.json`, repo `settings.json` already has `env.ANTHROPIC_BASE_URL` → run succeeds, bili installer called once.
  - `check_restore`: answer `r` → dest is a link, a `.bak-*` holds the plain file's content.
  - `missing_tool_fails_early`: exit 1, message names `jq`, `$HOME` has no links.
  - `runs_from_other_cwd`: `cd /; "$HOME/linkdir/setup.sh" pi` (a symlink to the fake repo's script) works.
  - `pi_only_touches_pi`: `setup.sh pi` creates nothing under `~/.claude` and `calls.log` has no `claude`/`bili`/`npm` lines.
- [ ] **Step 2:** `bash test/setup_test.sh` → all FAIL (no setup.sh yet).
- [ ] **Step 3:** Implement `setup.sh`.
- [ ] **Step 4:** `bash test/setup_test.sh` → all PASS; `nix run nixpkgs#shellcheck -- setup.sh test/setup_test.sh` clean.
- [ ] **Step 5:** Commit (if agreed).

### Task 5: claude/settings.json, mcp.json, bili.json; pi bridge strict MCP

**Files:**
- Create: `claude/settings.json`, `claude/mcp.json`, `claude/bili.json`
- Modify: `pi/claude-bridge.json` (`.provider.strictMcpConfig`: `false` → `true`). `~/.pi/agent/*` are already linked to `pi/`, but the bridge loads its config once at startup, so it applies to newly started pi processes (Task 6 Step 7 uses a fresh one). (The spec already records these decisions.)

- [ ] **Step 1:** `claude/settings.json` = `jq '. + {model:"opus", effortLevel:"medium"}' ~/.claude/settings.json` (keeps theme, Orca/herdr hooks, statusLine). Secret grep → no hits. (Task 6 Step 2 refreshes it right before linking.)
- [ ] **Step 2:** `claude/mcp.json` = `{"rea": <pi/mcp.json's rea entry verbatim>, "agentmemory": {"type":"stdio","command":"agent-memory","args":["serve","--mcp"],"env":{"AGENT_MEMORY_DIR":"~/.pi/agent/memory"}}}` — `agentmemory` only if Task 3 passed; its `args` as confirmed in Task 3 Step 1.
- [ ] **Step 3:** `claude/bili.json` = `{"autoUpdate": true, "claude": {"nativePort": 18790}, "compress": {"modelContextLimit": 200000, "maxContextLimit": "75%"}}` (keys from bili 0.1.216 `docs/configuration.md`; re-check `claude.nativePort` and `compress` there).
- [ ] **Step 4:** `jq . claude/*.json >/dev/null` → valid; `jq -e '.provider.strictMcpConfig == true' pi/claude-bridge.json`.
- [ ] **Step 5:** Commit (if agreed).

### Task 6: Real run on this machine (meiwa) and verification

Steps 1–4 are the user handoff (Global Constraints): the agent prints them as one block and stops; the user runs them in a plain terminal and pastes the output back.

- [ ] **Step 0 (agent, before handoff):** `./setup.sh --check </dev/null`; review every reported diff with the user (a pi or Claude link a writer replaced would otherwise be backed up and reverted by Step 3). The handoff block also starts with an interactive `./setup.sh --check`, since closing sessions can rewrite files after Step 0. The block prints `command -v claude; claude --version` (setup.sh puts `~/.local/bin` first) and the literal snapshot path, which the final report reuses.
- [ ] **Step 1:** Confirm `pgrep -a claude; pgrep -af '/pi( |$)'` show nothing. Snapshot to a durable place: `S=~/.local/state/claude-setup-$(date +%Y%m%d-%H%M%S); mkdir -p "$S"; chmod 700 "$S"; cp -a ~/.claude/settings.json ~/.claude.json "$S/"`.
- [ ] **Step 2:** Refresh: `jq '. + {model:"opus", effortLevel:"medium"}' "$S/settings.json"` → `claude/settings.json` if it differs from the Task 5 version (Orca/herdr may have written since).
- [ ] **Step 3:** `./setup.sh all`. Expected: `~/.claude/settings.json.bak-*` created, links ok, bili installed + set up, MCP/marketplaces/plugins added.
- [ ] **Step 4:** `./setup.sh --check` → exit 0. `./setup.sh all` again → `0 changed`.
- [ ] **Step 5:** `git diff claude/settings.json` shows only `extraKnownMarketplaces`, `enabledPlugins`, bili's managed block. Secret grep → no hits.
- [ ] **Step 6: Scripted checks:**
  - `claude mcp list`: rea, basic-memory (was agentmemory), bili connected; context7 connector still present under bili (else install `context7@claude-plugins-official` and note it).
  - `claude plugin list --json` installed contains every id from Task 4.
  - `claude -p --output-format json 'Reply ok'` → `modelUsage` has `claude-opus-5-5`, and bili's log/`bili doctor` shows the request went through the proxy. `bili --version` reported.
  - (Moved to the handoff block, after Step 4: start one interactive `claude`, exit; then `git diff --stat claude/settings.json` and `./setup.sh --check`.) **Stop point:** if bili's SessionStart re-pin changed the file or broke the link here or in Step 7, stop and ask the user before continuing.
  - `claude -p 'List the names of your available skills, comma-separated, nothing else.'` contains `cobra-viper`, `go`, `brainstorming`, `ponytail`.
  - LSP: in a temp Go module with a type error, `claude -p 'Use the LSP to report diagnostics for main.go'` reports it; in an `.html` file with a CSS error inside `<style>` (`p { color: ; }`) the html-lsp reports it (the HTML server doesn't validate markup itself, so an unclosed tag shows nothing). `gopls` and `vscode-html-language-server` are on PATH on meiwa; if one is missing, run `claude` under `nix shell nixpkgs#gopls nixpkgs#vscode-langservers-extracted -c …`. Other servers: `command -v` report only.
- [ ] **Step 7: pi through the bridge:** in a freshly started pi, one turn on `claude-bridge` with `CLAUDE_BRIDGE_DEBUG=1`; it answers; the CC child log shows bili's base URL, no rea/basic-memory/bili MCP (strict), whether plugin MCP servers (chrome-devtools) or LSP servers start, and which plugin hooks fired (superpowers/ponytail SessionStart). Then `git diff --stat claude/settings.json` (no new change) and `./setup.sh --check` exit 0, so pi turns don't break the link either. Report the hooks and plugin servers to the user; if they inject a second bootstrap into pi, ask how to handle it (not in scope to fix here).
- [ ] **Step 8: Interactive checklist with the user:** `/agents` lists the 4 agents (explore as the dotfiles one); start 2 reviewers at once → `/tasks` shows both running, each with its model and effort; a tiny superpowers plan uses `worker` and `reviewer` without passed models; Orca hooks/statusline work in an Orca pane; ponytail band doesn't replace Orca's statusline; (superseded 2026-11-25: Basic Memory replaced agentmemory; see `2026-11-25-basic-memory.md`) Basic Memory writes and finds a note.
- [ ] **Step 9:** Final report includes the rollback recipe:
  ```
  bili plugin remove claude
  claude plugin uninstall <each id>; claude plugin marketplace remove claude-plugins-official ponytail dotfiles
  claude mcp remove --scope user rea; claude mcp remove --scope user basic-memory
  rm ~/.claude/settings.json ~/.claude/agents ~/.claude/CLAUDE.md ~/.config/billion-context/billion-context.json
  cp -a <snapshot>/settings.json ~/.claude/settings.json     # or: cp <snapshot>/.claude.json ~/.claude.json (Claude closed; discards all Claude state changes since the snapshot)
  git -C ~/iac/dotfiles checkout claude/settings.json      # uninstalls above write through the link into the repo
  ```
  (verify each command name against `--help` before printing it).
- [ ] **Step 10:** Commit remaining changes (if agreed).
