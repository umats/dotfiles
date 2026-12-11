# dotfiles

pi, Claude Code, shell, terminal and editor (Zed, vim) config. `setup.sh` links or copies it
into `$HOME`, installs Claude plugins, marketplaces and MCP servers, prunes what this
repo doesn't declare, and clones the pinned zsh plugins.

| Repo | Linked to |
|------|-----------|
| `agents/pi/*.json`, `agents/shared/AGENTS.md` | `~/.pi/agent/` (`web-search.json` → `~/.pi/`) |
| `agents/claude/agents` | `~/.claude/` |
| `agents/shared/AGENTS.md` | `~/.claude/CLAUDE.md` |
| `home/<path>` (every tracked file) | `~/<path>` (`./setup.sh home`, see [Shell and terminal](#shell-and-terminal)) |

| Repo | Copied to (per user) |
|------|----------------------|
| `agents/claude/settings.json` | `~/.claude/settings.json`, plus what bili and `claude plugin` add (its `ANTHROPIC_BASE_URL`/`DISABLE_AUTO_COMPACT` env, its hooks, `enabledPlugins`, `extraKnownMarketplaces`); those stay out of the repo |
| `agents/shared/bili.json` | `~/.config/billion-context/billion-context.json`, with this user's port |

bili's proxy port is `claude.nativePort` in `agents/shared/bili.json` (18790). Users
sharing a host need different ports: `BILI_PORTS` at the top of `setup.sh`
sets them (`umats` → 18791, `tsubu` on Windows → 18792).

`agents/claude/mcp.json` lists the MCP servers, `setup.sh` (top) the marketplaces and
plugins. Context is kept small by the context-mode plugin plus bili
(billion-context), which is installed at its latest version and updates itself
(`autoUpdate` in `agents/shared/bili.json`).

| Memory | Where |
|--------|-------|
| Claude | Native auto-memory, `~/.claude/projects/<project>/memory` |
| pi | `pi-memory`, `~/.pi/agent/memory` (not shared with Claude) |

Telemetry is off: Claude via `DISABLE_TELEMETRY`, `DISABLE_ERROR_REPORTING`
and `CLAUDE_CODE_DISABLE_FEEDBACK_SURVEY` in `agents/claude/settings.json` `env`
(`DISABLE_TELEMETRY` also turns off feature flags, so Remote Control may be
unavailable); pi via `enableInstallTelemetry`/`enableAnalytics: false` in
`agents/pi/settings.json`.

## Set up a system

Do this once on each machine, as each user who runs pi/Claude (`tsubus`, `umats`).

1. **Prerequisites.** (macOS and Windows: `./setup.sh deps` installs all of this, see
   [Installing the tools](#installing-the-tools-setupsh-deps).) `claude` and `pi` installed, plus `git`, `jq` and `npm`
   on `PATH` (`setup.sh` stops if one is missing). On NixOS hosts
   `git`/`jq` come from `base/core.nix` in `~/iac/nixos`, and the
   `roles/ai-cli` role provides the LSP servers the Claude LSP plugins use.
   `~/.local/bin` must be on your login `PATH` (bili is installed there);
   `setup.sh claude` warns if it isn't.
2. **Clone to `~/iac/dotfiles`.**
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
   ./setup.sh            # or: ./setup.sh pi | ./setup.sh claude | ./setup.sh home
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
   `agents/claude/settings.json`: run `git checkout agents/claude/settings.json agents/shared/bili.json`
   after the apply.)

## Shell and terminal

`./setup.sh home` links every git-tracked file under `home/` to the same path
under `$HOME` (untracked files are ignored; `git` is required; the Windows-only
and remapped files are marked in the table) and, when `zsh`
is on `PATH`, clones the zsh plugins. `setup.sh` (no argument) includes it.

| Repo | Linked to |
|------|-----------|
| `home/.zshrc` | `~/.zshrc` (prompt: Starship if installed, else the `gentoo` theme) |
| `home/.bashrc`, `home/.bash_profile` (Windows only) | `~/.bashrc`, `~/.bash_profile` for Git Bash |
| `home/.config/powershell/Microsoft.PowerShell_profile.ps1` (Windows only) | `Documents\WindowsPowerShell\` (Windows PowerShell 5.1; PowerShell 7 is not mapped) |
| `home/.config/ghostty/config` | `~/.config/ghostty/config` |
| `home/.config/wezterm/wezterm.lua` | `~/.config/wezterm/wezterm.lua` |
| `home/.config/starship.toml` (catppuccin-powerline preset, `ayu_dark` palette, plus hostname) | `~/.config/starship.toml` |
| `home/.config/zed/*` (settings incl. extensions to install) | `~/.config/zed/` (Windows: `%APPDATA%\Zed\`) |
| `home/.vimrc` (when added) | `~/.vimrc` |

Binaries (zsh, ghostty, wezterm, fzf, eza, ...) come from your
package manager; `setup.sh` only places config. To sync another file, put it under `home/` at
its path relative to `$HOME`, `git add` it (only tracked files are linked) and rerun
`./setup.sh home`. VS Code uses its own Settings Sync and is not handled here.

**Plugins.** `zsh-plugins.txt` holds one `name|url|rev` line per plugin (`rev` is
a commit or tag). Mapping, by name: `ohmyzsh` → `~/.local/share/zsh/oh-my-zsh`, any other name →
`~/.local/share/zsh/plugins/<name>`. A missing clone is made, a clone not at its
`rev` is fetched and checked out, a directory that isn't a git clone is reported
and left alone. A failed clone or fetch is a warning (counted as left/problem),
not an abort. Pins: oh-my-zsh `52d93f1`, alias-tips
`41cb143`, zsh-autosuggestions `a411ef3` (v0.7.0), zsh-syntax-highlighting `36a3c0f` (0.7.0).
alias-tips needs `python3`. To bump a plugin, edit
its `rev` and rerun `./setup.sh home`. Upgrading from powerlevel10k leaves `~/.p10k.zsh`
and `~/.local/share/zsh/powerlevel10k` behind; delete them by hand.

**Reloading.** Nothing reloads on its own after `setup.sh home` changes a file:
start a new zsh and reload or restart ghostty/wezterm as needed. Desktop and
window-manager config (hyprland, i3, waybar, dunst, rofi) stays in the nixos repo.

**Per OS.**
- **Linux:** `git`, `jq`, `zsh` (and `python3` for alias-tips) from the package manager.
- **macOS:** run `/bin/bash ./setup.sh deps` (the system bash 3.2 can run it; the other
  parts need bash 4+, which `deps` installs). macOS 12.3+ (for `readlink -f`). See
  [Installing the tools](#installing-the-tools-setupsh-deps).
- **Windows:** see [Windows](#windows) (symlinks need Developer Mode). The PowerShell profile only runs if the
  execution policy allows it (`Set-ExecutionPolicy -Scope CurrentUser RemoteSigned`). The Starship
  prompt needs a Nerd Font (`deps` installs JetBrainsMono Nerd Font). The plugin step
  runs only if `zsh` is on `PATH`. The clones
  are made with `core.autocrlf=false`, `core.eol=lf` and `core.symlinks=true`
  (also stored in each clone) so plugin symlinks and scripts survive Git for Windows' defaults.
- **NixOS:** these files are no longer generated by home-manager. On each host run
  `nixos-rebuild switch` first (home-manager drops its links for every user), then
  every home-manager user of that host (`tsubus` on all hosts but hyuga and hanawa; `umats` on
  meiwa, nankatsu, toho and hyuga; hanawa has none) runs `./setup.sh home`. `setup.sh` leaves a destination that is
  still a link into `/nix/store` alone and reports it (`--check` exit 2, apply
  `left alone`): switch to the updated config, then rerun. Until then interactive zsh
  is the plain system zsh. Hosts or users that never run `setup.sh` get plain system zsh
  plus the session variables.
- **Rolling back** to an older NixOS generation: its `home-manager-<user>.service`
  fails on collisions with the repo links whose content differs (login still works).
  Remove those links (`setup.sh home` recreates them later), then
  `systemctl restart home-manager-<user>`.

## Installing the tools (`setup.sh deps`)

`./setup.sh deps` installs what this config uses on macOS (Homebrew) and Windows
(winget, from Git Bash). On Linux the nixos repo manages packages, so it installs only
Claude Code, pi (official `curl` installers) and qmd (needs `npm`) if they're missing.
It is opt-in: `setup.sh` and `all` never install software. It takes no other
arguments (`--check` and `--deploy` are not supported with it).

- **macOS:** formulae `bash jq git fzf zoxide eza starship node uv gh ffmpeg yt-dlp`; casks `wezterm ghostty zed google-chrome font-jetbrains-mono-nerd-font`
  (installed with `--adopt`, so an identical app already in `/Applications` is taken over;
  a cask that fails because of an older hand-installed app: remove the app and rerun).
- **Windows:** `jqlang.jq junegunn.fzf ajeetdsouza.zoxide eza-community.eza Starship.Starship
  OpenJS.NodeJS.LTS astral-sh.uv GitHub.cli Gyan.FFmpeg yt-dlp.yt-dlp Google.Chrome wez.wezterm ZedIndustries.Zed DEVCOM.JetBrainsMonoNerdFont` (Git comes with Git Bash;
  Ghostty has no Windows build). A tool already on `PATH` from scoop, nvm and the like
  counts as installed.
- **All three:** qmd (`npm install -g @tobilu/qmd`, for pi-memory search; to `~/.local` on macOS/Linux), Claude Code (official installer) and pi (official installer, last, because it
  may ask a question; Enter accepts).
- It needs Homebrew or winget already installed and says so if not (`https://brew.sh`;
  App Installer from the Microsoft Store). It doesn't install them. If brew isn't on
  `PATH`, `deps` finds it for its own run and prints the `brew shellenv` line to add to
  `~/.zprofile`.
- Claude Code installs to `~/.local/bin`; add it to `PATH` in `~/.zprofile` if it isn't.
- One line per item (`ok`, `installed`, `install failed`), then
  `deps: N installed, N ok, N failed`. A failed item doesn't stop the rest; the exit code
  is 1 if any failed. Anything already installed is skipped, so rerunning is safe.
- A user who doesn't own the Homebrew prefix (a second admin on the Mac) installs through
  `brew as-brew-user`, which runs brew as the owner via sudo (expect a password prompt per
  package it installs). Font casks go to `/Library/Fonts` for every user; one the current user can't see
  (installed earlier into the owner's `~/Library/Fonts`) is reinstalled there.
- The font is JetBrainsMono Nerd Font (WezTerm, Ghostty and Zed use its Mono variant; WezTerm
  and Ghostty fall back to their built-in JetBrains Mono without it). On Windows it is a
  machine-wide install, so expect a UAC prompt. Windows Terminal, the PowerShell console and
  mintty (the Git Bash window) are not managed here: pick "JetBrainsMono Nerd Font Mono" in their settings by hand.
- Afterwards open a new shell so new `PATH` entries apply, then run `./setup.sh`.

## Windows

`setup.sh` also runs on Windows 11 from Git Bash (Claude Code runs its hooks
there too). The steps above apply, with these differences:

- **PowerShell:** `.\setup.ps1` takes the same arguments as `setup.sh` (`.\setup.ps1 deps`,
  `.\setup.ps1 --check`, ...). It only locates Git for Windows' bash and runs `setup.sh` with it,
  so Git for Windows is still required. On a fresh Windows, scripts may be blocked: run it as
  `powershell -ExecutionPolicy Bypass -File .\setup.ps1 ...` (or `Set-ExecutionPolicy -Scope CurrentUser RemoteSigned` once).

- **Symlinks** need Developer Mode (Settings > System > Advanced > For
  developers), or a Git Bash run as administrator. `setup.sh` sets
  `MSYS=winsymlinks:nativestrict`, so `ln -s` fails instead of silently copying,
  and it stops early if it can't create a link (`--check` reports it).
- **Prerequisites:** run `./setup.sh deps` (open a new shell after it), see
  [Installing the tools](#installing-the-tools-setupsh-deps).
  `setup.sh` calls `jq -b` because jq.exe writes CRLF otherwise. Git for Windows sets `core.autocrlf=true`, so
  `.gitattributes` forces LF checkouts. Clone after that file exists (or re-check
  out), or bash chokes on `setup.sh`.
- **bili** is installed with npm prefix `~/.local/bin` (npm on Windows puts the
  shims in the prefix itself, not in `bin/`). There is no systemd, so no
  `bili-proxy` service: bili's SessionStart hook spawns the proxy itself
  (`attachExternal` only matters when a daemon is already listening).
- **MCP:** servers with `"command": "npx"` are registered as `cmd /c npx ...`.
  `rea`'s jadx jar is only installed on Linux, so its jadx tools are unavailable.
- **herdr hook:** the SessionStart hook in `agents/claude/settings.json` runs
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

### One-time: `pi/` and `claude/` moved under `agents/`

Machines set up before this move migrate on their next `./setup.sh`: the links
(`~/.pi/agent/*`, `~/.claude/agents`, `~/.claude/CLAUDE.md`) are re-pointed and the
`dotfiles` marketplace is re-added from the new path (installed plugins stay).

- Close pi/Claude sessions first. Between the pull and `./setup.sh` the links and the
  marketplace point at paths that are gone, so run `./setup.sh` (all parts; `home` or `pi`
  alone, also via `--deploy`, leaves links dangling) right away.
- Untracked files in `pi/` or `claude/` (for example an agent created under
  `claude/agents/`) keep the old dir and stop loading. Before pulling, check
  `git status --short --ignored pi claude` and move anything there under `agents/`.
- A local edit to `pi/settings.json` (pi writes through its link) makes a plain pull abort
  with "local changes would be overwritten": `git stash && git pull && git stash pop`
  puts the edit at `agents/pi/settings.json`.
- The first run skips pi pruning once (`pi prune skipped: ... was not a link`), because
  the settings link was dangling. The next run prunes normally.
- `--deploy` to a target still on the old HEAD: the diff includes the rename, so the
  `settings.json` exception doesn't apply and a local pi edit asks y/N. On `y` the edit goes
  to the stash; `git stash pop` on the target lands it at `agents/pi/settings.json`.
  `--deploy --check` only fast-forwards and checks, leaving the links dangling there:
  deploy this commit without `--check`.
- Windows is unverified: claude.exe may store `C:\...` as the marketplace path. After the
  move run `./setup.sh --check` on the Windows host; `marketplace dotfiles` and the link
  lines must be ok.

## Deploy to other machines

```bash
./setup.sh [pi|claude|home|all] [--check] --deploy user@host[,user@host...]
```

Brings each target account up to the pushed git state: over ssh it clones this repo
(same path relative to `$HOME`, from this clone's `origin`) if missing, fast-forwards it
to `origin`, then runs that clone's `./setup.sh` with the same part and
`--check`. Targets are handled one at a time and a failing target doesn't stop the next
one. Nothing runs locally. Exit: 1 if any target failed, else 2 if a `--check` found
problems or skipped a target, else 0.

- Targets are passed to `ssh` as given, so `~/.ssh/config` aliases work as `user@alias`. Your key must
  reach every target (`BatchMode`: no password prompts) and each target must already be
  in your local `known_hosts` (ssh to it once first).
- Each target account clones and pulls from `origin` with its own key for that host.
  The git host must already be in its `known_hosts`, otherwise the first deploy fails
  with "Host key verification failed" (under a terminal, git may prompt instead).
- `setup.sh` runs in the target's login shell, so bash 4+, git and the part's tools must
  be on its login `PATH` (Homebrew on macOS; a bash 4+ in `/opt/homebrew/bin` or
  `/usr/local/bin` is used even when it comes after `/bin`).
- Only pushed commits are deployed; targets follow their checked-out branch's upstream (`origin`'s default branch for a fresh clone). Uncommitted
  changes are not deployed, and a warning is printed if local commits are unpushed.
- Changes on a target (uncommitted edits to tracked files, or unpushed commits) are listed
  and you're asked whether to overwrite them. `y`: uncommitted edits are stashed
  on the target (`git stash list`; never re-applied), unpushed commits are kept
  on a new branch `dotfiles-before-deploy-<timestamp>`, and the clone is reset to `origin`. Anything else,
  or no input (stdin empty, e.g. `</dev/null` or cron; piped answers are read, one line
  per asked target), skips that target: the run still exits 0 (with `--check`, 2).
  Untracked files never count.
- Edits pi makes to `agents/pi/settings.json` don't count and are kept, unless `origin` changed
  that file too; then you're asked like for any other change.
- An untracked file where `origin` now has a tracked file makes that target fail;
  nothing is overwritten.
- `--check` still clones and fast-forwards the targets (and resets one after you answer
  `y`). Its prompts need a terminal, and ssh
  then prints "Connection to X closed." after each target. "adopt" copies the target's
  file into that target's clone and leaves it there; until you push it from there,
  the next deploy to that target asks before overwriting it.
- It doesn't run `nixos-rebuild`, doesn't push, and doesn't support Windows targets.

## Tests

```bash
bash test/setup_test.sh
shellcheck setup.sh test/setup_test.sh
```
