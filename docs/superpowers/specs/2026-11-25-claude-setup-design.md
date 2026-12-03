# Design: Claude Code config in dotfiles + one setup script

Date: 2026-11-25. Status: draft, awaiting approval.

## Intent

Make Claude Code (2.1.332, Claude Max subscription, OAuth login) work as close as possible to the
current pi setup, with its config versioned in this repo next to `pi/`. One script links both
tools' configs from the repo into a user's home, so a new machine is one command away.

## Goals

- `claude/` folder in this repo holding all Claude Code config that can live in git.
- `setup.sh [pi|claude|all] [--check]` that links pi's and Claude's configs into `$HOME`.
- Subagents and models that match the user's workflow:
  brainstorm/design → plan → dual blind plan review → implement → dual blind diff review.
- Same rules (AGENTS.md) for pi and Claude. Memory is separate (user, 2026-11-25): pi keeps `pi-memory` (`~/.pi/agent/memory`), Claude uses Basic Memory (`~/basic-memory`).
- The user's own pi extensions served as Claude plugins where possible.

## Non-goals

- Replacing pi. pi keeps working, with two accepted changes (user, 2026-11-25): pi's
  `claude-bridge` turns go through bili (the bridge loads `~/.claude/settings.json`, where bili's
  `env.ANTHROPIC_BASE_URL` lives), and `pi/claude-bridge.json` gets `"strictMcpConfig": true` so
  Claude's MCP servers don't load inside pi.
- pi-green (user: not now).
- Ports of codemode, pi-lens' code-graph tools (`module_report`, `symbol_search`, …), fff,
  prompt-template loops, pi-web-access extras, pi-subagents' `contact_supervisor`/chained workflows.
  Claude's built-in WebSearch/WebFetch cover basic web access.
- A PowerShell LSP plugin, a golangci-lint hook (my call; easy to add later).
- Installing language servers: NixOS provides them (nixos 8668436, b1dfa67).
- Managing `~/.claude/skills/` (Orca-managed) or `~/.claude/hooks/` (herdr-managed).

## Constraints

- `~/.claude.json` holds Claude's working state and must never be symlinked or committed.
  MCP servers go there via `claude mcp add-json --scope user`.
- `~/.claude/settings.json` is rewritten by Orca, herdr, bili and Claude itself, sometimes by
  atomic rename, which replaces a symlink with a plain file (known upstream issues #40857, #57852).
  User chose: **symlink + check** (`--check` detects and repairs).
- No secrets in the repo. `.credentials.json`, caches, `projects/`, `sessions/` stay out.
- Global rules: nothing is committed or pushed unless the user asks.

## Approaches considered

1. **Copy files into `$HOME`** (no links). Simple, but edits in `~/.claude` never reach the repo.
2. **Generate `settings.json`** from a repo template plus machine-local parts (Orca/herdr hooks).
   Clean, but more code, and the user dropped this ("forget what I said").
3. **Symlink + check** — chosen by the user. The repo file is the source of truth, and external
   tools' entries (Orca, herdr, bili) are committed in it. `--check` catches links that a tool
   replaced with a plain file and offers to restore them after showing the diff.

## Layout

```
dotfiles/
├── pi/                      (unchanged)
├── claude/
│   ├── settings.json        → ~/.claude/settings.json            (symlink)
│   ├── agents/              → ~/.claude/agents                   (symlink, whole dir)
│   │   ├── explore.md
│   │   ├── worker.md
│   │   ├── reviewer.md
│   │   └── researcher.md
│   ├── mcp.json             → registered with `claude mcp add-json --scope user`
│   ├── bili.json            → ~/.config/billion-context/billion-context.json (symlink)
│   ├── .claude-plugin/marketplace.json   (local marketplace "dotfiles")
│   └── plugins/html-lsp/                 (local HTML LSP plugin)
├── setup.sh
└── docs/superpowers/specs/2026-11-25-claude-setup-design.md
```

`~/.claude/CLAUDE.md` → `pi/AGENTS.md` (symlink): one rule file for both agents.

## settings.json

Starts as a copy of today's `~/.claude/settings.json` (theme, Orca and herdr hooks, Orca
statusline) so nothing that works today breaks. Adds:

- `"model": "opus"` (Opus 5.5) and `"effortLevel": "medium"` — main conversation.
- `"permissions": {"deny": ["Agent(Explore)"]}` — disables the built-in `Explore` subagent so only our lowercase `explore` is used (matching is case-sensitive; built-in `Plan` stays).
- `extraKnownMarketplaces` + `enabledPlugins` for the plugins below.
- bili's managed entries (`env.ANTHROPIC_BASE_URL`, `env.DISABLE_AUTO_COMPACT`, its
  SessionStart/SubagentStart hooks), as written by `bili plugin install claude`.

### Fork mode

Verified on 2.1.332: with fork mode on (default), the Agent tool's prompt tells Claude to fork
itself (`subagent_type: "fork"`) for open-ended questions and research, including parallel forks,
and says "Subagents run in the background". In the interactive terminal Claude then cannot wait for
any subagent. **User decision: keep fork mode on (default), no setting.** Consequences:

- Every subagent (reviewer, worker, …) runs in the background; sequential steps (plan → reviews →
  fix → worker → reviews) continue when completion notifications arrive.
- Claude may fork for side research instead of using `researcher`/`explore`; forks run on the
  main model (Opus, medium).
- Manual forks: `/subtask <task>`.
- Turning it off later is one line: `"env": {"CLAUDE_CODE_FORK_SUBAGENT": "0"}`.

## Subagents

| Agent | Replaces (pi) | Model | Effort | Tools | Prompt |
|---|---|---|---|---|---|
| main conversation | main | Opus 5.5 | medium | all | — |
| **explore** (replaces built-in Explore, which is denied) | scout | haiku | low | read-only search | short: read-only code search, quick/medium/thorough depth |
| **worker** | worker | sonnet | high | all | short: do the task as briefed, follow the plan, test, report changed files + what wasn't verified |
| **reviewer** | reviewer + evidence-auditor | opus | high | Read, Grep, Glob, Bash (for `git diff`), WebSearch, WebFetch; no Edit/Write | blind review, never looks for other reviews; findings P0–P2 with `file:line`; APPROVE/BLOCK verdict; states what it didn't verify; also checks research claims against sources |
| **researcher** | researcher | sonnet | medium | WebSearch, WebFetch, Read, Write | short brief, a source for every claim |
| general-purpose (built-in) | delegate | session model | session effort | all | built-in |
| Plan, claude, helpers (built-in) | — | — | — | — | built-in |
| fork (automatic or `/subtask`, built-in) | oracle | session model | session effort | all | built-in |

Prompts are adapted from pi-subagents' agent prompts where one exists.

Two lines are added to the shared `pi/AGENTS.md` so superpowers can't override the models
(superpowers otherwise picks a model per task and sends work to general-purpose; a per-call model
beats the agent's own):

- "Implementation subagents (including superpowers' implementer) use the `worker` subagent; don't pass a model or effort."
- "Reviews use the `reviewer` subagent; don't pass a model."

pi-subagents has agents with the same names, so the lines read correctly in pi too.

## Plugins

| Plugin | Source | Replaces |
|---|---|---|
| superpowers | `claude-plugins-official` | pi superpowers |
| ponytail | `claude plugin marketplace add DietrichGebert/ponytail`, `claude plugin install ponytail@ponytail` (5.3.3, verified manifests) | pi ponytail |
| context7 | claude.ai connector (no plugin; `context7@claude-plugins-official` only if bili hides the connector) | `@upstash/context7-pi` |
| tsubus-agent-skills | local `dotfiles` marketplace, npm source `tsubus-agent-skills` | npm `tsubus-agent-skills` |
| chrome-devtools-mcp | `claude-plugins-official` | `@narumitw/pi-chrome-devtools` |
| gopls-lsp, typescript-lsp, pyright-lsp, jdtls-lsp, csharp-lsp, php-lsp | `claude-plugins-official` | pi-lens diagnostics |
| html-lsp | local marketplace in `claude/` → `vscode-html-language-server --stdio` for `.html`/`.htm` | — |

`claude-plugins-official` is the GitHub marketplace `anthropics/claude-plugins-official`; it is
used instead of the claude.ai-synced directory so plugins don't depend on account features that
bili's custom base URL can disable.

tsubus-agent-skills uses its npm package because 6 skills are imported at pack time and are
gitignored, so the git tree lacks them. No change in that repo.

## MCP servers (`claude/mcp.json`)

Registered by `setup.sh` with `claude mcp add-json --scope user <name> '<json>'`, skipped if
already present with the same config:

- **rea**: `npx -y rea-agents@6.7.0 mcp`, env `REA_JADX_MCP_JAR` (same as `pi/mcp.json`).
- **basic-memory**: `basic-memory mcp` (Basic Memory, basicmachines-co/basic-memory, AGPL-3.0,
  stdio, no daemon), env `BASIC_MEMORY_NO_PROMOS=1` (turns off promos and anonymous telemetry).
  Installed by `setup.sh` with `uv tool install --managed-python basic-memory` when missing
  (the nix Python fails on greenlet's `libstdc++`; uv's managed Python works via nix-ld); it
  upgrades itself (`auto_update` in `~/.basic-memory/config.json`). Notes live in `~/basic-memory`.
  It replaces myagentmemory, which shared pi-memory's files; the old files are not imported.
  See `docs/superpowers/plans/2026-11-25-basic-memory.md`.

## Context management: bili (billion-context)

> Superseded 2026-11-29: bili was removed; context management is now the context-mode plugin plus native auto-compaction (`CLAUDE_CODE_AUTO_COMPACT_WINDOW=150000`; raised to 200000 on 2026-11-29, lowered back on 2026-12-03 to cut late-session context for quality; provisional, an estimated ~125K trigger, unmeasured, pending a quality benchmark).

Replaces pi-vcc + pi-context-roll (user's choice). Installed with
`npm install -g billion-context --prefix=~/.local`, set up with `bili plugin install claude`
(writes the managed block into settings.json and an MCP entry into `~/.claude.json`).
Config `claude/bili.json`: `{"autoUpdate":true,"claude":{"nativePort":18790},"compress":{"modelContextLimit":200000,"maxContextLimit":"75%"}}`.

Known from the 2026-11-25 trial (one headless run each): peak context 149k vs 237k and −33% cost,
but bili's summaries lost 3 of 5 recall items that plain Claude kept. User accepted this.

Installed at the latest version; bili updates itself (`"autoUpdate": true`, user's choice 2026-11-25; was pinned to 0.1.216). Known costs:
`/remote-control` disappears while bili routes traffic (bili #4693); pi's bridged turns are
compressed too and fail while the proxy is down; plugin hooks (superpowers, ponytail) may also
fire inside pi turns (checked after setup and reported).

## setup.sh

`setup.sh [pi|claude|all] [--check]`, bash, default `all`, run from anywhere (resolves the repo
from its own path).

- **pi**: links `~/.pi/agent/{AGENTS.md,claude-bridge.json,context-roll.json,mcp.json,
  model-aliases.json,pi-vcc-config.json,settings.json}` and `~/.pi/web-search.json` to `pi/`.
  The existing `~/.pi/agent/agents → pi/agents` link is dangling (dir removed in 3d797e0);
  setup.sh doesn't create it and `--check` reports it.
- **claude**: links the files in "Layout", registers MCP servers, adds marketplaces, installs
  plugins, installs and sets up bili, installs Basic Memory (`uv tool install --managed-python`).
- A real file or dir in the way is moved to `<path>.bak-<timestamp>` first; never deleted.
- Idempotent: a second run changes nothing that is already in place.
- `--check`: changes nothing by default; lists missing links, links pointing elsewhere, dangling
  links, and links replaced by plain files. For a replaced file it shows the diff and asks whether
  to copy the plain file's content into the repo, restore the link, or skip.
- Needs `claude`, `npm`, `git`, `jq`, `find` (and `uv` when applying); fails with a clear message if one is missing.

## Verification after setup

- `claude` starts with Opus 5.5 / medium; `/agents` lists explore, worker, reviewer, researcher.
- `/tasks` shows each subagent's model and effort; 2 reviewers started together run at once.
- A small superpowers plan actually uses `worker` and `reviewer` without passed models.
- Haiku accepts `effort: low` (drop the field if Claude ignores it).
- LSP diagnostics appear for a Go file and for a CSS/JS error inside an HTML file (the HTML server doesn't validate markup).
- Basic Memory writes and finds a note; Orca hooks and statusline still work; ponytail's band
  doesn't replace Orca's statusline.
- `setup.sh --check` is clean; a second `setup.sh` run changes nothing.

## Calls made after the builder check (mine; user can override)

- **Target machines:** the committed `settings.json` is for the user's NixOS ai-cli hosts, which
  all have herdr (roles/ai-cli.nix). Orca's hooks guard themselves and do nothing without Orca.
  bili's `ANTHROPIC_BASE_URL` would break Claude where bili isn't set up, so `setup.sh claude`
  installs bili before it links anything (a failed install leaves `$HOME` unchanged). The file has no secrets or tokens
  (checked: only `/home/tsubus` paths).
- **Memory server:** agentmemory (myagentmemory) was replaced by Basic Memory on 2026-11-25
  (see the Basic Memory plan); Claude and pi no longer share memory.
- **bili vs the symlink:** `setup.sh` links `settings.json`, then runs `bili plugin install
  claude`, which writes through the link. If it replaced the link instead, the script shows the
  diff, adopts the installer's file into the repo, and relinks.
- **AGENTS.md:** shared as-is; it's 17 lines of generic rules with nothing pi-specific.
- **Verification:** what `claude -p` can check is scripted; the interactive items (`/agents`,
  `/tasks`, LSP, statusline) are a checklist we go through together.

## Left to the builder

Agent prompt wording, script structure, the exact chrome-devtools MCP package, and the order of
setup steps.
