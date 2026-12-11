#!/usr/bin/env bash
# Link pi and Claude Code config from this repo into $HOME (Claude's settings.json
# and the bili config are per-user copies, see settings_file) and register
# Claude Code MCP servers, marketplaces and plugins. Also prunes what the repo
# doesn't declare: undeclared Claude plugins, marketplaces, MCP servers,
# ~/.mcp.json and user-written skills/commands/hooks/rules/output-styles are
# removed through the claude CLI or moved (never deleted) to
# ~/.local/state/dotfiles-setup/pruned-<timestamp>; --check only reports them.
# The same goes for pi: npm packages and git clones that agents/pi/settings.json doesn't
# list, and extensions/skills/prompts in ~/.pi/agent.
#
# The `home` part links every file tracked under home/ to the same path in $HOME
# (shell and terminal config; the bash and PowerShell files only on Windows, see link_home) and clones the zsh plugins pinned in
# zsh-plugins.txt (only if zsh is installed).
#
# Usage: setup.sh [pi|claude|home|all] [--check] [--deploy user@host[,user@host...]]
#        setup.sh deps
# --deploy runs this script on each target over ssh (clone/pull of origin first)
# instead of locally; see "Deploy to other machines" in README.md.
# `deps` (alone) installs the packages and apps this config needs on macOS (brew) and
# Windows Git Bash (winget), and only claude, pi and qmd on Linux; it is never part of `all`.
# Exit: 0 success / clean check, 1 error, 2 --check found problems (or, with --deploy --check, skipped a target).
set -euo pipefail

# `setup.sh deps`: install what this repo's config needs on macOS (brew) and Windows (winget);
# on Linux only claude, pi (official installers) and qmd (npm), the rest comes from the nixos repo.
# gh, ffmpeg, yt-dlp, Chrome and qmd are for pi's extensions (pi-web-access, pi-chrome-devtools, pi-memory).
# Runs before the bash-4 check on purpose: a new Mac only has bash 3.2, so keep this block
# bash 3.2 safe (no declare -A, mapfile, ${v,,}; no "${a[@]}" on a possibly-empty array).
deps() {
  local os=linux n_installed=0 n_ok=0 n_failed=0 item name id b owner prefix
  local formulae=(bash jq git fzf zoxide eza starship node uv gh ffmpeg yt-dlp) casks=(wezterm ghostty zed google-chrome font-jetbrains-mono-nerd-font)
  # name|winget id. Git comes with Git Bash; Ghostty has no Windows build.
  local winget_pkgs=(
    "jq|jqlang.jq" "fzf|junegunn.fzf" "zoxide|ajeetdsouza.zoxide" "eza|eza-community.eza" "starship|Starship.Starship"
    "node|OpenJS.NodeJS.LTS" "uv|astral-sh.uv" "gh|GitHub.cli" "ffmpeg|Gyan.FFmpeg" "yt-dlp|yt-dlp.yt-dlp"
    "chrome|Google.Chrome" "wezterm|wez.wezterm" "zed|ZedIndustries.Zed"
    "font-jetbrains-mono-nerd-font|DEVCOM.JetBrainsMonoNerdFont"
  )
  # Tools that may have been installed outside winget (scoop, nvm, uv's own script).
  local winget_cli=" jq fzf zoxide eza starship node uv gh ffmpeg yt-dlp "
  # winget's Node changes only the registry PATH, and pi's installer needs npm from it.
  local ps_reload="\$env:Path=[Environment]::GetEnvironmentVariable('Path','Machine')+';'+[Environment]::GetEnvironmentVariable('Path','User')"
  case "${OSTYPE:-}" in
    darwin*) os=mac ;;
    msys* | cygwin*) os=windows ;;
  esac

  tally() { # NAME ok|installed|failed
    case "$2" in
      ok) n_ok=$((n_ok + 1)); echo "$1: ok" ;;
      installed) n_installed=$((n_installed + 1)); echo "$1: installed" ;;
      *) n_failed=$((n_failed + 1)); echo "$1: install failed" ;;
    esac
  }
  # Installed only if winget lists it afterwards: its exit codes are unreliable through Git Bash.
  winget_has() { winget list -e --id "$1" --accept-source-agreements >/dev/null 2>&1; }
  install_claude() {
    if [[ $os == windows ]]; then
      powershell -NoProfile -Command "$ps_reload; irm https://claude.ai/install.ps1 | iex"
    else
      curl -fsSL https://claude.ai/install.sh | bash
    fi
  }
  # pi-memory's search backend; npm (node) is on PATH, except right after winget installed it.
  install_qmd() {
    if [[ $os == windows ]]; then
      powershell -NoProfile -Command "$ps_reload; npm.cmd install -g @tobilu/qmd"
    else
      npm install -g --prefix "$HOME/.local" @tobilu/qmd # a prefix the user owns: nix store and another user's brew are read-only
    fi
  }
  # `| cat` keeps stdout off a tty so the macOS installer skips "Start pi now?", which would exec pi mid-run.
  install_pi() {
    if [[ $os == windows ]]; then
      powershell -NoProfile -Command "$ps_reload; irm https://pi.dev/install.ps1 | iex" | cat
    else
      curl -fsSL https://pi.dev/install.sh | sh | cat
    fi
  }

  case "$os" in
    mac)
      if ! command -v brew >/dev/null 2>&1; then
        # A fresh Homebrew install isn't on PATH yet.
        for b in /opt/homebrew/bin/brew /usr/local/bin/brew; do
          if [[ -x $b ]]; then
            eval "$("$b" shellenv)"
            echo "deps: brew is not on PATH in new shells; add eval \"\$($b shellenv)\" to ~/.zprofile"
            break
          fi
        done
      fi
      command -v brew >/dev/null 2>&1 || {
        echo "setup.sh: Homebrew not found; install it from https://brew.sh, then rerun" >&2
        exit 1
      }
      # Homebrew only supports installs by the prefix owner; as-brew-user switches to it via sudo.
      prefix=$(brew --prefix)
      owner=$(/usr/bin/stat -L -f %Su "$prefix")
      brew_install() {
        if [[ $owner == "$(id -un)" || $owner == root ]]; then # root: old Intel /usr/local
          brew "$@"
        else # cd /: the owner can't read this user's cwd
          (cd / && brew as-brew-user "$@")
        fi
      }
      [[ $owner == "$(id -un)" || $owner == root ]] ||
        echo "deps: Homebrew belongs to $owner; installing as $owner via sudo (may ask your password per package)"
      # A font cask installed by another user lives in their ~/Library/Fonts, out of this user's sight.
      # shortcut: assumes font files start with the cask name minus font- and dashes; list file prefixes per cask if a new font breaks it.
      font_visible() {
        local f want
        want=$(printf %s "${1#font-}" | tr -d - | tr '[:upper:]' '[:lower:]')
        for f in "$HOME"/Library/Fonts/* /Library/Fonts/*; do
          case "$(printf %s "${f##*/}" | tr '[:upper:]' '[:lower:]')" in "$want"*) return 0 ;; esac
        done
        return 1
      }
      # Installed checks look on disk: as a non-owner, `brew list` fails on Homebrew's lock files.
      for name in "${formulae[@]}"; do
        if [[ -d $prefix/opt/$name ]]; then
          tally "$name" ok
        elif brew_install install "$name"; then
          tally "$name" installed
        else
          tally "$name" failed
        fi
      done
      for name in "${casks[@]}"; do
        if [[ ! -d $prefix/Caskroom/$name/.metadata ]]; then # approximates brew's Cask#installed?
          # /Library/Fonts: fonts for every user of the Mac
          if brew_install install --cask --adopt --fontdir=/Library/Fonts "$name"; then
            tally "$name" installed
          else
            tally "$name" failed
          fi
        elif [[ $name != font-* ]] || font_visible "$name"; then
          tally "$name" ok
        elif brew_install reinstall --cask --fontdir=/Library/Fonts "$name"; then
          tally "$name" installed
        else
          tally "$name" failed
        fi
      done
      ;;
    windows)
      command -v winget >/dev/null 2>&1 || {
        echo "setup.sh: winget not found; install App Installer from the Microsoft Store, then rerun" >&2
        exit 1
      }
      for item in "${winget_pkgs[@]}"; do
        name="${item%%|*}"
        id="${item#*|}"
        if winget_has "$id" || { [[ $winget_cli == *" $name "* ]] && command -v "$name" >/dev/null 2>&1; }; then
          tally "$name" ok
        elif { winget install -e --id "$id" --accept-package-agreements --accept-source-agreements --disable-interactivity </dev/null || true; } && winget_has "$id"; then
          tally "$name" installed
        else
          tally "$name" failed
        fi
      done
      ;;
    *)
      echo "deps: packages on Linux come from the nixos repo; only claude, pi and qmd installed here"
      ;;
  esac

  # WSL may append the Windows PATH: a Windows claude/pi under /mnt/ doesn't count on Linux.
  have() { b=$(command -v "$1" 2>/dev/null) && [[ $os != linux || $b != /mnt/* ]]; }
  if have qmd || [[ -x $HOME/.local/bin/qmd ]] || [[ -n ${APPDATA:-} && -e $APPDATA/npm/qmd.cmd ]]; then
    tally qmd ok
  elif install_qmd; then
    tally qmd installed
  else
    tally qmd failed
  fi
  # claude before pi: pi's installer asks questions on /dev/tty, so it goes last.
  if have claude || [[ -x $HOME/.local/bin/claude ]]; then
    tally claude ok
  elif install_claude; then
    tally claude installed
  else
    tally claude failed
  fi
  if have pi || [[ -x $HOME/.pi/agent/bin/pi ]]; then
    tally pi ok
  elif install_pi; then
    tally pi installed
  else
    tally pi failed
  fi
  echo "deps: $n_installed installed, $n_ok ok, $n_failed failed"
  exit $((n_failed > 0))
}
if [[ ${1:-} == deps ]]; then
  (($# == 1)) || { echo "usage: setup.sh deps" >&2; exit 1; }
  deps
fi

# The parts below need bash 4+ (macOS ships 3.2).
if ((BASH_VERSINFO[0] < 4)) && [[ -f ${BASH_SOURCE[0]:-} ]]; then # e.g. Homebrew after /bin in PATH
  for b in /opt/homebrew/bin/bash /usr/local/bin/bash; do
    [[ -x $b ]] && exec "$b" "${BASH_SOURCE[0]}" "$@"
  done
fi
((BASH_VERSINFO[0] >= 4)) || {
  echo "setup.sh: bash 4+ required (brew install bash)" >&2
  exit 1
}

REPO="$(dirname "$(readlink -f "${BASH_SOURCE[0]}")")"

BILI_PACKAGE="billion-context" # latest; bili self-updates (autoUpdate in agents/shared/bili.json)
# bili's native proxy port per user (two users on one host can't share one); others use agents/shared/bili.json's.
# The NixOS bili-proxy user service reads this port from the bili config.
# tsubu: Windows; 18790 there is the NixOS WSL distro's bili-proxy, forwarded to Windows localhost.
declare -A BILI_PORTS=([umats]=18791 [tsubu]=18792)
MARKETPLACES=(
  "claude-plugins-official|anthropics/claude-plugins-official"
  "ponytail|DietrichGebert/ponytail"
  "context-mode|mksglu/context-mode"
  "dotfiles|$REPO/agents/claude"
)
PLUGINS=(
  superpowers@claude-plugins-official
  ponytail@ponytail
  chrome-devtools-mcp@claude-plugins-official
  gopls-lsp@claude-plugins-official
  typescript-lsp@claude-plugins-official
  pyright-lsp@claude-plugins-official
  jdtls-lsp@claude-plugins-official
  csharp-lsp@claude-plugins-official
  php-lsp@claude-plugins-official
  html-lsp@dotfiles
  tsubus-agent-skills@dotfiles
  context-mode@context-mode
)

usage() {
  echo "usage: setup.sh [pi|claude|home|all] [--check] [--deploy user@host[,...]] | setup.sh deps" >&2
  exit 1
}

part=all
check=0
deploying=0
deploy_to=""
while (($#)); do
  case "$1" in
    pi | claude | home | all) part="$1" ;;
    --check) check=1 ;;
    --deploy)
      (($# >= 2)) || usage
      deploying=1
      deploy_to="$2"
      shift
      ;;
    *) usage ;;
  esac
  shift
done

targets=()
if ((deploying)); then
  # Check the raw value: `read -a` drops a trailing empty field and stops at a newline.
  [[ -n $deploy_to && $deploy_to != *, && $deploy_to != *[[:space:]]* ]] || usage
  IFS=, read -ra targets <<<"$deploy_to"
  # A leading "-" would be read by ssh as an option.
  target_re='^[^-@[:space:],][^@[:space:],]*@[^@[:space:],]+$'
  for t in "${targets[@]}"; do [[ $t =~ $target_re ]] || usage; done
fi

# Brings each target account up to origin's state: one ssh per target, run one at a time.
# A target clone with local changes (tracked edits except agents/pi/settings.json, unpushed
# commits) is listed and you're asked to overwrite them; no answer skips the target.
# Never returns: exits 1 if any target failed, else 2 if any reported problems (or, with
# --check, was skipped), else 0.
# Defined before die() and the tool checks: only ssh and git are needed locally.
deploy() {
  local rel url flags="" tty_opt=-n unpushed t rc answer q_rel guard spec setup first second
  local n_ok=0 n_problems=0 n_skipped=0 n_failed=0 failed=()
  rel="${REPO#"$(readlink -f "$HOME")"/}"
  [[ $rel != "$REPO" ]] || { echo "deploy: $REPO is not under $HOME" >&2; exit 1; }
  url="$(git -C "$REPO" remote get-url origin 2>/dev/null)" || { echo "deploy: no origin remote" >&2; exit 1; }
  unpushed="$(git -C "$REPO" rev-list --count '@{u}..HEAD' 2>/dev/null)" || unpushed=0
  ((unpushed == 0)) || echo "deploy: local commits not pushed; targets get origin's state"
  ((check)) && flags=" --check"
  # Remote pieces, POSIX sh syntax; printf %q may emit $'...' for odd characters (bash/zsh only).
  # Single-quoted so $(...), $r, $? and "$@" expand on the target. No newlines: %q would emit $'...'.
  q_rel="$(printf %q "$rel")"
  guard='{ git rev-parse -q --verify "@{u}" >/dev/null || { echo "no upstream branch"; exit 1; }; }'
  # The pathspec "$@" leaves agents/pi/settings.json out unless origin changed it (pi edits that file itself).
  spec='{ if git diff --quiet HEAD "@{u}" -- agents/pi/settings.json; then set -- . ":(exclude)agents/pi/settings.json"; else set -- .; fi; }'
  # rc 3 is reserved for "has local changes".
  # shellcheck disable=SC2016 # the remote shell expands these, not this one
  setup='{ ./setup.sh '"$(printf %q "$part")$flags"' || { r=$?; [ "$r" -eq 3 ] && r=1; exit "$r"; }; }'
  first="cd && { [ -d $q_rel/.git ] || git clone -q $(printf %q "$url") $q_rel; } && cd $q_rel && git fetch -q && $guard && $spec"
  # shellcheck disable=SC2016 # the remote shell expands these, not this one
  first+=' && { if [ -n "$(git status --porcelain -uno -- "$@")" ] || [ "$(git rev-list --count "@{u}..HEAD" 2>/dev/null)" != 0 ]; then'
  first+=' git status --short -uno -- "$@"; git --no-pager log --oneline "@{u}..HEAD" 2>/dev/null; exit 3; fi; }'
  first+=" && git merge --ff-only -q \"@{u}\" && $setup"
  # After a y: stash the edits, keep the old HEAD on a branch, reset to origin. --keep refuses to overwrite untracked files.
  second="cd && cd $q_rel && git fetch -q && $guard && $spec"
  # shellcheck disable=SC2016 # the remote shell expands these, not this one
  second+=' && { [ -z "$(git status --porcelain -uno -- "$@")" ] || { git -c user.name=dotfiles -c user.email=dotfiles@localhost stash push -q -- "$@"'
  second+=' && echo "uncommitted changes saved: git stash list"; }; }'
  # Only with unpushed commits; a new name each time so an earlier backup is never moved.
  # shellcheck disable=SC2016 # the remote shell expands these, not this one
  second+=' && { [ "$(git rev-list --count "@{u}..HEAD")" = 0 ] || { b="dotfiles-before-deploy-$(date +%Y%m%d%H%M%S)"'
  # shellcheck disable=SC2016 # the remote shell expands these, not this one
  second+=' && git branch "$b" HEAD && echo "previous HEAD saved as branch $b"; }; }'
  second+=" && git reset -q --keep \"@{u}\" && $setup"
  # ssh runs commands in a non-login shell (no Homebrew PATH on macOS): start a login shell.
  first="exec \"\$SHELL\" -lc $(printf %q "$first")"
  second="exec \"\$SHELL\" -lc $(printf %q "$second")"
  ((check)) && [[ -t 0 ]] && tty_opt=-t # only --check prompts; a tty adds CRLF and "Connection closed" noise
  for t in "${targets[@]}"; do
    echo "== deploy $t"
    rc=0
    ssh -o BatchMode=yes -o ConnectTimeout=10 "$tty_opt" "$t" "$first" || rc=$?
    if ((rc == 3)); then
      read -r -p "$t: local changes above. Overwrite them? [y/N] " answer || answer=n
      if [[ $answer == [yY] ]]; then
        rc=0
        ssh -o BatchMode=yes -o ConnectTimeout=10 "$tty_opt" "$t" "$second" || rc=$?
      else
        echo "$t: skipped (local changes kept)"
        n_skipped=$((n_skipped + 1))
        continue
      fi
    fi
    if ((rc == 0)); then
      echo "$t: ok"
      n_ok=$((n_ok + 1))
    elif ((rc == 2 && check)); then
      echo "$t: problems"
      n_problems=$((n_problems + 1))
    else
      echo "$t: failed (exit $rc)"
      n_failed=$((n_failed + 1))
      failed+=("$t")
    fi
  done
  echo "deploy: $n_ok ok, $n_problems problems, $n_skipped skipped, $n_failed failed"
  if ((n_failed)); then
    echo "failed: ${failed[*]}"
    exit 1
  fi
  if ((n_problems || (check && n_skipped))); then exit 2; fi
  exit 0
}
if ((deploying)); then deploy; fi

# Windows (Git Bash): see "Windows" in README.md.
windows=0
case "${OSTYPE:-}" in msys* | cygwin*) windows=1 ;; esac
npm_prefix="$HOME/.local"
if ((windows)); then
  export MSYS="${MSYS:+$MSYS }winsymlinks:nativestrict" # ln -s fails instead of silently copying
  npm_prefix="$HOME/.local/bin"                          # npm on Windows puts bins in the prefix itself, not in bin/
fi

do_pi=0
do_claude=0
do_home=0
[[ $part == pi || $part == all ]] && do_pi=1
[[ $part == claude || $part == all ]] && do_claude=1
[[ $part == home || $part == all ]] && do_home=1

# Only the claude part installs into ~/.local/bin; check the PATH the user started with.
if ((do_claude)); then
  case ":$PATH:" in
    *":$HOME/.local/bin:"*) ;;
    *) echo "PATH: $HOME/.local/bin is not on your login PATH; add it so bili is found" ;;
  esac
fi
PATH="$HOME/.local/bin:$PATH"

# Claude files that are not in the repo but must never be pruned (globs on <dir>/<name>).
KEEP_FILES=(
  'skills/synced'
  'commands/acp-cache.md'
  'hooks/herdr-agent-state.sh'
)

# pi files that are not in the repo but must never be pruned (globs on <dir>/<name> under ~/.pi/agent).
PI_KEEP_FILES=(
  'extensions/herdr-agent-state.ts'
)

changed=0
ok=0
problems=0
left=0
pruned_dir=""
snapshot_done=0

die() {
  echo "setup.sh: $*" >&2
  exit 1
}

# --- prerequisites (before any change) ---------------------------------------

required=(jq readlink find)
((do_pi && !check)) && required+=(npm)
((do_claude)) && required+=(claude npm git)
((do_home)) && required+=(git)
for tool in "${required[@]}"; do
  command -v "$tool" >/dev/null 2>&1 || die "required tool not found: $tool"
done
# jq.exe ends lines with CRLF unless told otherwise. Defined after the check, which would find the function.
((windows)) && jq() { command jq -b "$@"; }

# Succeeds if this user can create native symlinks (Windows: Developer Mode or admin).
symlinks_ok() {
  local dir rc=0
  dir="$(mktemp -d)" || return 1
  touch "$dir/target" && ln -s "$dir/target" "$dir/link" 2>/dev/null && [[ -L $dir/link ]] || rc=1
  rm -rf "$dir"
  return "$rc"
}
if ((windows)) && ! symlinks_ok; then
  msg="cannot create symlinks: turn on Developer Mode (Settings > System > Advanced > For developers), then rerun"
  ((check)) || die "$msg"
  echo "symlinks: $msg"
  problems=$((problems + 1))
fi

# --- links ---------------------------------------------------------------------

# Prints ok | missing | wrong | dangling | plain for DEST relative to SRC.
link_state() {
  local src="$1" dest="$2"
  if [[ -L $dest ]]; then
    if [[ "$(readlink -f "$dest")" == "$(readlink -f "$src")" ]]; then
      echo ok
    elif [[ ! -e $dest ]]; then
      echo dangling
    else
      echo wrong
    fi
  elif [[ -e $dest ]]; then
    echo plain
  else
    echo missing
  fi
}

show_diff() {
  local src="$1" dest="$2"
  if [[ -f $dest ]]; then
    diff -u "$src" "$dest" || true
  else
    echo "$dest: is a directory, not diffed"
  fi
}

# Echoes the first unused DEST.bak-<timestamp>[-N] path.
backup_path() {
  local dest="$1" stamp base candidate n=1
  stamp="$(date +%Y%m%d-%H%M%S)"
  base="$dest.bak-$stamp"
  candidate="$base"
  while [[ -e $candidate || -L $candidate ]]; do
    n=$((n + 1))
    candidate="$base-$((n - 1))"
  done
  echo "$candidate"
}

# Moves DEST to DEST.bak-<timestamp>[-N]; echoes the backup path.
backup() {
  local dest="$1" candidate
  candidate="$(backup_path "$dest")"
  mv -n "$dest" "$candidate"
  if [[ -e $dest || -L $dest || ! ( -e $candidate || -L $candidate ) ]]; then
    die "$dest: could not move to $candidate"
  fi
  echo "$candidate"
}

make_link() {
  local src="$1" dest="$2"
  mkdir -p "$(dirname "$dest")"
  ln -sfn "$src" "$dest"
}

link_apply() {
  local src="$1" dest="$2" state bak
  state="$(link_state "$src" "$dest")"
  case "$state" in
    ok)
      ok=$((ok + 1))
      echo "$dest: ok"
      ;;
    missing)
      make_link "$src" "$dest"
      changed=$((changed + 1))
      echo "$dest: linked to $src"
      ;;
    wrong | dangling)
      make_link "$src" "$dest"
      changed=$((changed + 1))
      echo "$dest: replaced $state link, now linked to $src"
      ;;
    plain)
      echo "$dest: is not a link; differences from repo (see --check to adopt them instead):"
      show_diff "$src" "$dest"
      bak="$(backup "$dest")"
      make_link "$src" "$dest"
      changed=$((changed + 1))
      echo "$dest: moved to $bak, linked to $src"
      ;;
  esac
}

# Copies file DEST over SRC and verifies it; fails (leaving DEST alone) otherwise.
copy_into_repo() {
  local src="$1" dest="$2"
  cp -f -- "$dest" "$src" || {
    echo "$dest: not adopted: copy to $src failed"
    return 1
  }
  cmp -s -- "$dest" "$src" || {
    echo "$dest: not adopted: copy mismatch"
    return 1
  }
}

adopt() {
  local src="$1" dest="$2" status
  status="$(git -C "$REPO" status --porcelain -- "$src" 2>/dev/null)" || {
    echo "$dest: not adopted: cannot check $src with git"
    return 1
  }
  if [[ -n $status ]]; then
    echo "$dest: not adopted: $src has uncommitted changes in the repo"
    return 1
  fi
  copy_into_repo "$src" "$dest" || return 1
  make_link "$src" "$dest"
  echo "$dest: adopted into $src and relinked"
}

restore() {
  local src="$1" dest="$2" bak
  bak="$(backup "$dest")"
  make_link "$src" "$dest"
  echo "$dest: moved to $bak, relinked to $src"
}

link_check() {
  local src="$1" dest="$2" state answer=s resolved=0
  state="$(link_state "$src" "$dest")"
  case "$state" in
    ok)
      ok=$((ok + 1))
      echo "$dest: ok"
      return
      ;;
    missing) echo "$dest: missing (should link to $src)" ;;
    wrong) echo "$dest: wrong target $(readlink "$dest") (should be $src)" ;;
    dangling) echo "$dest: dangling link (should be $src)" ;;
    plain)
      echo "$dest: replaced by plain file or directory; differences from repo:"
      show_diff "$src" "$dest"
      read -r -p "[a]dopt into repo / [r]estore link / [s]kip: " answer || answer=s
      case "$answer" in
        a)
          if [[ -f $dest ]]; then
            adopt "$src" "$dest" && resolved=1
          else
            echo "$dest: not adopted: a directory cannot be adopted"
          fi
          ;;
        r)
          restore "$src" "$dest"
          resolved=1
          ;;
        *) echo "$dest: skipped" ;;
      esac
      ;;
  esac
  if ((resolved)); then
    ok=$((ok + 1))
  else
    problems=$((problems + 1))
  fi
}

link() {
  if ((check)); then link_check "$@"; else link_apply "$@"; fi
}

link_pi() {
  local f src
  for f in claude-bridge.json mcp.json model-aliases.json pi-vcc-config.json settings.json; do
    src="$REPO/agents/pi/$f"
    # agents/pi/mcp.<user>.json replaces the shared mcp.json for that user (pi reads one user file)
    [[ $f == mcp.json && -f $REPO/agents/pi/mcp.$(id -un).json ]] && src="$REPO/agents/pi/mcp.$(id -un).json"
    link "$src" "$HOME/.pi/agent/$f"
  done
  link "$REPO/agents/shared/AGENTS.md" "$HOME/.pi/agent/AGENTS.md"
  link "$REPO/agents/pi/web-search.json" "$HOME/.pi/web-search.json"
  if [[ -L $HOME/.pi/agent/agents && ! -e $HOME/.pi/agent/agents ]]; then
    echo "$HOME/.pi/agent/agents: warning: dangling link (known leftover), left alone"
  fi
}

link_claude() {
  settings_file
  link "$REPO/agents/claude/agents" "$HOME/.claude/agents"
  link "$REPO/agents/shared/AGENTS.md" "$HOME/.claude/CLAUDE.md"
  bili_file
}

# Links every file tracked under home/ to the same path in $HOME; the Git Bash and Windows
# PowerShell files only on Windows, so another OS's own ~/.bashrc is never replaced. A DEST that is a link into
# /nix/store is home-manager's; replacing it would make its next activation abort.
link_home() {
  local files rel dest
  [[ -d $REPO/home ]] || return 0
  files="$(git -C "$REPO" ls-files -z -- home | tr '\0' '\n')" || die "$REPO: git ls-files failed"
  # fd 3: link_check prompts on stdin
  while IFS= read -r -u 3 rel; do
    [[ -n $rel ]] || continue
    dest="$HOME/${rel#home/}"
    # Zed on Windows reads %APPDATA%\Zed, not ~/.config/zed.
    if ((windows)) && [[ $rel == home/.config/zed/* ]]; then dest="$(cygpath -u "$APPDATA")/Zed/${rel#home/.config/zed/}"; fi
    case "$rel" in
      home/.bashrc | home/.bash_profile) ((windows)) || continue ;;
      # Windows PowerShell 5.1 reads its profile from Documents, which may be redirected (cygpath -O).
      home/.config/powershell/*) if ((windows)); then dest="$(cygpath -O)/WindowsPowerShell/${rel#home/.config/powershell/}"; else continue; fi ;;
    esac
    if [[ -L $dest && "$(readlink "$dest")" == /nix/store/* ]]; then
      echo "$dest: managed by home-manager (link into /nix/store): switch to the updated nixos config first, then rerun"
      if ((check)); then problems=$((problems + 1)); else left=$((left + 1)); fi
      continue
    fi
    link "$REPO/$rel" "$dest"
  done 3<<<"$files"
}

# --- per-user copies -------------------------------------------------------------

claude_settings="$HOME/.claude/settings.json"
claude_json="$HOME/.claude.json"
bili_config="${XDG_CONFIG_HOME:-$HOME/.config}/billion-context/billion-context.json"

# settings.json parts that bili and the claude CLI write and own: never compared, never put in the repo.
# shortcut: a hook group counts as bili's if any of its commands is, fine while bili writes its own groups.
# shellcheck disable=SC2016 # jq program, $m is a jq variable
SETTINGS_JQ='
def bili_entry: type == "object" and any(.hooks[]?; (.command? // "") | tostring | contains("billion-context/"));
def owned_env: .key == "ANTHROPIC_BASE_URL" or .key == "DISABLE_AUTO_COMPACT";
def strip:
  (if (.env | type) == "object" then .env |= with_entries(select(owned_env | not)) else . end)
  | del(.enabledPlugins, .extraKnownMarketplaces)
  | (if (.hooks | type) == "object" then
      .hooks |= (map_values(if type == "array" then map(select(bili_entry | not)) else . end) | with_entries(select(.value != [])))
    else . end)
  | (if .hooks == {} then del(.hooks) else . end)
  | (if .env == {} then del(.env) else . end);
def machine:
  {env: (if (.env | type) == "object" then .env | with_entries(select(owned_env)) else {} end),
   hooks: (if (.hooks | type) == "object" then
      .hooks | map_values(if type == "array" then map(select(bili_entry)) else [] end) | with_entries(select(.value != []))
    else {} end)}
  + (if has("enabledPlugins") then {enabledPlugins} else {} end)
  + (if has("extraKnownMarketplaces") then {extraKnownMarketplaces} else {} end);
def with_machine($m):
  (if ($m.env | length) > 0 then .env = ((.env // {}) + $m.env) else . end)
  | reduce ($m.hooks | to_entries[]) as $e (.; .hooks[$e.key] = ((.hooks[$e.key] // []) + $e.value))
  | . + ($m | del(.env, .hooks));
'

json_object() { jq -e 'type == "object"' "$1" >/dev/null 2>&1; }

stripped() { jq -S "$SETTINGS_JQ strip" "$1"; }

# Repo settings.json with the bili/CLI parts of FILE (if given) added back.
settings_desired() {
  local m='{"env":{},"hooks":{}}'
  [[ -n $1 ]] && m="$(jq -c "$SETTINGS_JQ machine" "$1")"
  jq --argjson m "$m" "$SETTINGS_JQ strip | with_machine(\$m)" "$REPO/agents/claude/settings.json"
}

# Replaces DEST (a file or a link, never written through) with CONTENT.
write_file() {
  local dest="$1" tmp
  mkdir -p "$(dirname "$dest")"
  tmp="$(mktemp "$dest.tmp-XXXXXX")"
  # [[ ! -d ]] stands in for GNU mv -T (not on macOS): never move into a directory or a link to one.
  if ! { [[ ! -d $dest ]] && printf '%s\n' "$2" >"$tmp" && chmod 644 "$tmp" && mv -f "$tmp" "$dest"; }; then
    rm -f "$tmp"
    die "$dest: could not write"
  fi
}

# Backs up the live settings.json and writes the repo version, keeping its bili/CLI parts.
settings_restore() {
  local desired from="" bak
  json_object "$claude_settings" && from="$claude_settings"
  desired="$(settings_desired "$from")" || die "$REPO/agents/claude/settings.json: cannot build settings"
  bak="$(backup "$claude_settings")"
  write_file "$claude_settings" "$desired"
  echo "$claude_settings: moved to $bak, rewritten from $REPO/agents/claude/settings.json"
}

settings_adopt() {
  local src="$REPO/agents/claude/settings.json" status content
  status="$(git -C "$REPO" status --porcelain -- "$src" 2>/dev/null)" || {
    echo "$claude_settings: not adopted: cannot check $src with git"
    return 1
  }
  if [[ -n $status ]]; then
    echo "$claude_settings: not adopted: $src has uncommitted changes in the repo"
    return 1
  fi
  content="$(jq "$SETTINGS_JQ strip" "$claude_settings")" || {
    echo "$claude_settings: not adopted: cannot read it"
    return 1
  }
  write_file "$src" "$content"
  echo "$claude_settings: adopted into $src (bili/plugin entries left out)"
}

# ~/.claude/settings.json is a per-user copy of the repo file plus what bili and the claude CLI add.
settings_file() {
  local dest="$claude_settings" src="$REPO/agents/claude/settings.json" answer=s desired from=""
  json_object "$src" || die "$src: not a JSON object"
  if [[ -L $dest ]]; then
    if ((check)); then
      extra_problem "$dest" "is a link (setup.sh converts it to a copy)"
      return
    fi
    json_object "$dest" && from="$dest"
    desired="$(settings_desired "$from")" || die "$src: cannot build settings"
    write_file "$dest" "$desired"
    extra_done "$dest" "link replaced by a copy of $src"
  elif [[ ! -e $dest ]]; then
    if ((check)); then
      extra_problem "$dest" "missing (setup.sh writes it)"
      return
    fi
    desired="$(settings_desired "")" || die "$src: cannot build settings"
    write_file "$dest" "$desired"
    extra_done "$dest" "written from $src"
  elif json_object "$dest" && [[ "$(stripped "$dest")" == "$(stripped "$src")" ]]; then
    extra_ok "$dest"
  else
    echo "$dest: differs from $src (bili/plugin entries ignored):"
    if json_object "$dest"; then
      diff -u <(stripped "$src") <(stripped "$dest") || true
    else
      diff -u "$src" "$dest" || true
    fi
    if ((!check)); then
      settings_restore
      changed=$((changed + 1))
      return
    fi
    if json_object "$dest"; then
      echo "(after a git pull the difference is usually the pulled change: skip, then apply)"
      read -r -p "[a]dopt into repo / [r]estore repo version / [s]kip: " answer || answer=s
    fi
    case "$answer" in
      a) if settings_adopt; then ok=$((ok + 1)); else problems=$((problems + 1)); fi ;;
      r)
        settings_restore
        ok=$((ok + 1))
        ;;
      *)
        echo "$dest: skipped"
        problems=$((problems + 1))
        ;;
    esac
  fi
}

bili_port="$(jq -r '.claude.nativePort // 18790' "$REPO/agents/shared/bili.json")" || die "agents/shared/bili.json: invalid JSON"
user="$(id -un)"
[[ -n ${BILI_PORTS[$user]:-} ]] && bili_port="${BILI_PORTS[$user]}"

# Starts the externally managed bili-proxy user unit; restarts it if CHANGED=1 (it must re-read the config).
# --no-pager: without it systemd 260 here spawns a missing pager and exits 141 (SIGPIPE).
bili_service() {
  local changed="$1" verb=start
  command -v systemctl >/dev/null 2>&1 || return 0
  if ! systemctl --user cat --no-pager bili-proxy.service >/dev/null 2>&1; then
    ((changed)) && echo "bili-proxy: no user unit or no user bus; start it with systemctl --user start bili-proxy"
    return 0
  fi
  ((changed)) && verb=restart
  # is-active: a failed unit condition still makes start/restart exit 0.
  if systemctl --user "$verb" bili-proxy.service && systemctl --user is-active -q bili-proxy.service; then
    ((changed)) && echo "bili-proxy: restarted (in-flight requests were dropped)"
  else
    echo "bili-proxy: $verb failed (systemctl --user status bili-proxy)"
  fi
  return 0
}

# The bili config is the repo's with this user's port.
bili_file() {
  local dest="$bili_config" src="$REPO/agents/shared/bili.json" desired bak="" note=""
  desired="$(jq --argjson p "$bili_port" '.claude.nativePort = $p' "$src")" || die "$src: invalid JSON"
  if [[ -f $dest && ! -L $dest ]] && jq -e --argjson d "$desired" '. == $d' "$dest" >/dev/null 2>&1; then
    extra_ok "$dest"
    ((check)) || bili_service 0
    return
  fi
  if [[ -e $dest && ! -L $dest ]]; then
    echo "$dest: differs from $src with port $bili_port:"
    diff -u <(printf '%s\n' "$desired") "$dest" || true
  fi
  if ((check)); then
    if [[ -L $dest ]]; then
      extra_problem "$dest" "is a link (setup.sh converts it to a copy)"
    elif [[ -e $dest ]]; then
      extra_problem "$dest" "setup.sh rewrites it"
    else
      extra_problem "$dest" "missing (setup.sh writes it)"
    fi
    return
  fi
  if [[ -e $dest && ! -L $dest ]]; then
    bak="$(backup "$dest")"
    note="moved to $bak, "
  fi
  write_file "$dest" "$desired"
  extra_done "$dest" "${note}written from $src (port $bili_port)"
  bili_service 1
}

# --- claude extras -------------------------------------------------------------

# Depends on what `bili plugin install claude` writes; if bili changes that, every run reinstalls it.
bili_ready() {
  [[ -f $claude_settings && -f $claude_json ]] || return 1
  jq -e --arg p "http://127.0.0.1:$bili_port/" '.env.ANTHROPIC_BASE_URL // "" | startswith($p)' "$claude_settings" >/dev/null 2>&1 \
    && jq -e --arg p "http://127.0.0.1:$bili_port" '.mcpServers.bili.env.BILI_MCP_PROXY == $p' "$claude_json" >/dev/null 2>&1
}

# mcp.json with leading "~/" in string values expanded to $HOME/. On Windows, npx
# servers run through "cmd /c" (npx is a .cmd script that claude can't spawn directly).
expanded_mcp() {
  jq -c --arg home "$HOME" --argjson win "$windows" '
    walk(if type == "string" and startswith("~/") then $home + "/" + .[2:] else . end)
    | if $win == 1 then
        map_values(if .command == "npx" then .args = ["/c", "npx"] + (.args // []) | .command = "cmd" else . end)
      else . end' \
    "$REPO/agents/claude/mcp.json"
}

# Prints the registered config of server NAME (empty if none).
current_mcp() {
  [[ -f $claude_json ]] || return 0
  jq -c --arg n "$1" '.mcpServers[$n] // empty' "$claude_json"
}

# Succeeds if CURRENT holds every key of DESIRED with the same value.
mcp_matches() {
  jq -n -e --argjson d "$1" --argjson c "$2" \
    '($c | with_entries(select(.key as $k | $d | has($k)))) == $d' >/dev/null
}

extra_ok() {
  ok=$((ok + 1))
  echo "$1: ok"
}

extra_problem() {
  problems=$((problems + 1))
  echo "$1: $2"
}

extra_done() {
  changed=$((changed + 1))
  echo "$1: $2"
}

# marketplace_points_at NAME DIR JSON: is NAME's listed .path the same directory as DIR?
# Leaves the listed path in marketplace_path (a local of the caller) for messages.
marketplace_points_at() {
  marketplace_path="$(jq -r --arg n "$1" '.[] | select(.name == $n) | .path // ""' <<<"$3")"
  if ((windows)) && [[ -n $marketplace_path ]]; then marketplace_path="$(cygpath -u "$marketplace_path")"; fi
  [[ $marketplace_path -ef $2 ]]
}

claude_extras() {
  local name desired current mcp_all marketplace_list plugin_json plugin_list plugin_enabled entry id source marketplace_path

  if bili_ready; then
    extra_ok "bili"
  elif ((check)); then
    extra_problem "bili" "not set up (run setup.sh claude)"
  else
    bili plugin install claude </dev/null
    extra_done "bili" "installed claude integration"
  fi

  mcp_all="$(expanded_mcp)"
  while IFS= read -r name; do
    desired="$(jq -c --arg n "$name" '.[$n]' <<<"$mcp_all")"
    current="$(current_mcp "$name")"
    if [[ -z $current ]]; then
      if ((check)); then
        extra_problem "mcp $name" "not registered"
      else
        claude mcp add-json --scope user "$name" "$desired" </dev/null
        extra_done "mcp $name" "registered"
      fi
    elif mcp_matches "$desired" "$current"; then
      extra_ok "mcp $name"
    elif ((check)); then
      extra_problem "mcp $name" "registered config differs from agents/claude/mcp.json"
    else
      claude mcp remove --scope user "$name" </dev/null
      claude mcp add-json --scope user "$name" "$desired" </dev/null
      extra_done "mcp $name" "re-registered with changed config"
    fi
  done < <(jq -r 'keys[]' "$REPO/agents/claude/mcp.json")

  marketplace_list="$(claude plugin marketplace list --json </dev/null)"
  for entry in "${MARKETPLACES[@]}"; do
    name="${entry%%|*}"
    source="${entry#*|}"
    if jq -e --arg n "$name" 'any(.[]; .name == $n)' <<<"$marketplace_list" >/dev/null; then
      if [[ $source != /* ]] || marketplace_points_at "$name" "$source" "$marketplace_list"; then
        extra_ok "marketplace $name"
      elif ((check)); then
        extra_problem "marketplace $name" "points at $marketplace_path, want $source"
      else
        # add over an existing name re-points it in place; installed plugins stay
        claude plugin marketplace add "$source" </dev/null
        marketplace_list="$(claude plugin marketplace list --json </dev/null)"
        if marketplace_points_at "$name" "$source" "$marketplace_list"; then
          extra_done "marketplace $name" "re-pointed to $source"
        else
          left=$((left + 1))
          echo "warning: marketplace $name: still points at $marketplace_path after add, want $source; left alone"
        fi
      fi
    elif ((check)); then
      extra_problem "marketplace $name" "not added"
    else
      claude plugin marketplace add "$source" </dev/null
      extra_done "marketplace $name" "added from $source"
    fi
  done

  plugin_json="$(claude plugin list --json </dev/null)"
  plugin_list="$(jq -r '.[].id' <<<"$plugin_json")"
  plugin_enabled="$(jq -r '.[] | select(.enabled) | .id' <<<"$plugin_json")"
  for id in "${PLUGINS[@]}"; do
    if grep -Fxq -- "$id" <<<"$plugin_enabled"; then
      extra_ok "plugin $id"
    elif grep -Fxq -- "$id" <<<"$plugin_list"; then
      # an interrupted run can leave enabledPlugins in a settings.json that a rerun backs up
      if ((check)); then
        extra_problem "plugin $id" "installed but disabled"
      else
        claude plugin enable --scope user "$id" </dev/null
        extra_done "plugin $id" "enabled"
      fi
    elif ((check)); then
      extra_problem "plugin $id" "not installed"
    else
      # npm-sourced plugins are fetched with `npm pack <registry tarball url>`, which npm's
      # allow-remote=none|root (set on some hosts) refuses with EALLOWREMOTE.
      npm_config_allow_remote=all claude plugin install --scope user "$id" </dev/null
      extra_done "plugin $id" "installed"
    fi
  done

  # ponytail's hook refreshes its status line script each session only once the file exists,
  # and never creates it when settings.json already sets statusLine (as the repo's does).
  local badge="$HOME/.claude/ponytail-statusline.sh"
  if [[ -e $badge ]]; then
    extra_ok "file $badge"
  elif ((check)); then
    extra_problem "file $badge" "missing (setup.sh creates it)"
  else
    : >"$badge"
    extra_done "file $badge" "created empty; ponytail fills it next session"
  fi
}

# --- prune ---------------------------------------------------------------------

# Creates the pruned dir once per run (call from the main shell, never inside $(...)).
ensure_pruned_dir() {
  [[ -z $pruned_dir ]] || return 0
  local base stamp candidate n=1
  base="${XDG_STATE_HOME:-$HOME/.local/state}/dotfiles-setup"
  stamp="$(date +%Y%m%d-%H%M%S)"
  mkdir -p "$base" || die "$base: cannot create the dir for removed files"
  candidate="$base/pruned-$stamp"
  # umask, not mkdir -m: Git Bash creates the dir but then fails setting the mode.
  until (umask 077 && mkdir "$candidate") 2>/dev/null; do
    [[ -e $candidate || -L $candidate ]] || die "$candidate: cannot create the dir for removed files"
    candidate="$base/pruned-$stamp-$n"
    n=$((n + 1))
  done
  pruned_dir="$candidate"
}

# Copies the CLI-managed state files into the pruned dir once, before the first CLI removal.
prepare_cli_removal() {
  ensure_pruned_dir
  ((snapshot_done)) && return 0
  local rel src dest
  for rel in .claude.json .claude/plugins/installed_plugins.json .claude/plugins/known_marketplaces.json; do
    src="$HOME/$rel"
    dest="$pruned_dir/$rel"
    [[ -f $src ]] || continue
    { mkdir -p "$(dirname "$dest")" && cp -- "$src" "$dest" && cmp -s -- "$src" "$dest" && chmod 600 "$dest"; } \
      || die "$src: could not copy to $dest, nothing removed"
  done
  snapshot_done=1
}

# Copies directory SRC (if it exists) to the same $HOME-relative path in the pruned dir.
copy_dir_to_pruned() {
  local src="$1" dest="$pruned_dir/${1#"$HOME"/}"
  [[ -d $src ]] || return 0
  { mkdir -p "$(dirname "$dest")" && cp -a -- "$src" "$dest"; } || die "$src: could not copy to $dest"
}

# Moves SRC to the same $HOME-relative path in the pruned dir; sets moved_to.
move_to_pruned() {
  local src="$1" dest
  ensure_pruned_dir
  dest="$pruned_dir/${src#"$HOME"/}"
  mkdir -p "$(dirname "$dest")" || die "$dest: cannot create parent dir"
  mv -n -- "$src" "$dest" || true
  if [[ -e $src || -L $src || ! ( -e $dest || -L $dest ) ]]; then
    die "$src: could not move to $dest"
  fi
  moved_to="$dest"
}

# After a CLI removal: counts it as done unless ITEM is still present (STILL_PRESENT = 0 | 1).
finish_removal() {
  local item="$1" still_present="$2"
  if ((still_present)); then
    left=$((left + 1))
    echo "warning: $item: removal had no effect, left alone"
  else
    extra_done "$item" "removed"
  fi
}

list_plugins() { (cd / && claude plugin list --json </dev/null); }

# Prints the undeclared user-scope plugin ids.
undeclared_plugins() {
  local declared id
  declared="$(printf '%s\n' "${PLUGINS[@]}")"
  while IFS= read -r id; do
    [[ $id == *@builtin ]] && continue
    grep -Fxq -- "$id" <<<"$declared" || echo "$id"
  done < <(list_plugins | jq -r '.[] | select(.scope == "user") | .id' | sort -u)
}

# Prints the non-user installs of plugin ID recorded in installed_plugins.json.
other_scope_installs() {
  local file="$HOME/.claude/plugins/installed_plugins.json"
  [[ -f $file ]] || return 0
  jq -c --arg id "$1" '[(.plugins[$id] // [])[] | select(.scope != "user")]' "$file"
}

# Prints the ids of installed plugins from marketplace NAME. User-scope installs of
# the ids listed in GONE (one per line) are treated as already uninstalled.
# Returns 1 if the installed state can't be read (caller keeps the marketplace).
marketplace_users() {
  local name="$1" gone="$2" file="$HOME/.claude/plugins/installed_plugins.json" id scope rows=""
  if [[ -f $file ]]; then
    rows="$(jq -r '(.plugins // {}) | to_entries[] | .key as $id | .value[] | "\($id)\t\(.scope)"' "$file")" || return 1
  fi
  rows+=$'\n'"$(list_plugins | jq -r '.[] | "\(.id)\t\(.scope)"')" || return 1
  while IFS=$'\t' read -r id scope; do
    [[ $id == *"@$name" ]] || continue
    if [[ $scope == user && -n $gone ]] && grep -Fxq -- "$id" <<<"$gone"; then continue; fi
    echo "$id"
  done <<<"$rows" | sort -u
}

prune_plugins() {
  local id plugin mkt before after now
  plugin_gone="$(undeclared_plugins)"
  [[ -n $plugin_gone ]] || return 0
  while IFS= read -r id; do
    if ((check)); then
      extra_problem "plugin $id" "not in repo (setup.sh removes it)"
      continue
    fi
    prepare_cli_removal
    plugin="${id%@*}"
    mkt="${id##*@}"
    copy_dir_to_pruned "$HOME/.claude/plugins/cache/$mkt/$plugin"
    before="$(other_scope_installs "$id")" || before=unreadable
    if ! (cd / && claude plugin uninstall --keep-data "$id" </dev/null); then
      echo "warning: plugin $id: uninstall command failed"
    fi
    # an unreadable plugin list counts as "still there", never as removed
    if ! now="$(list_plugins)" || jq -e --arg id "$id" 'any(.[]; .scope == "user" and .id == $id)' <<<"$now" >/dev/null; then
      finish_removal "plugin $id" 1
    else
      finish_removal "plugin $id" 0
    fi
    after="$(other_scope_installs "$id")" || after=unreadable
    [[ $before == "$after" ]] || echo "warning: plugin $id: installs at other scopes changed"
  done <<<"$plugin_gone"
  # --check uninstalls nothing: marketplace_users treats the reported extras as gone; apply reads fresh state
  ((check)) || plugin_gone=""
}

prune_marketplaces() {
  local entry name users now declared=""
  for entry in "${MARKETPLACES[@]}"; do declared+="${entry%%|*}"$'\n'; done
  while IFS= read -r name; do
    [[ -n $name ]] || continue
    grep -Fxq -- "$name" <<<"$declared" && continue
    if ! users="$(marketplace_users "$name" "$plugin_gone")"; then
      echo "warning: marketplace $name: installed plugins unreadable, left alone"
    elif [[ -n $users ]]; then
      users="${users//$'\n'/, }"
      echo "warning: marketplace $name still used by $users, left alone"
    elif ((check)); then
      extra_problem "marketplace $name" "not in repo (setup.sh removes it)"
    else
      prepare_cli_removal
      copy_dir_to_pruned "$HOME/.claude/plugins/marketplaces/$name"
      if ! (cd / && claude plugin marketplace remove "$name" </dev/null); then
        echo "warning: marketplace $name: remove command failed"
      fi
      if ! now="$(cd / && claude plugin marketplace list --json </dev/null)" || jq -e --arg n "$name" 'any(.[]; .name == $n)' <<<"$now" >/dev/null; then
        finish_removal "marketplace $name" 1
      else
        finish_removal "marketplace $name" 0
      fi
    fi
  done < <(cd / && claude plugin marketplace list --json </dev/null | jq -r '.[].name')
}

prune_mcp() {
  local name project declared
  [[ -f $claude_json ]] || return 0
  declared="$(jq -r 'keys[]' "$REPO/agents/claude/mcp.json")"$'\nbili'
  while IFS= read -r name; do
    grep -Fxq -- "$name" <<<"$declared" && continue
    if ((check)); then
      extra_problem "mcp $name" "not in repo (setup.sh removes it)"
      continue
    fi
    prepare_cli_removal
    if ! (cd / && claude mcp remove --scope user "$name" </dev/null); then
      echo "warning: mcp $name: remove command failed"
    fi
    if [[ -n "$(current_mcp "$name")" ]]; then finish_removal "mcp $name" 1; else finish_removal "mcp $name" 0; fi
  done < <(jq -r '.mcpServers // {} | keys[]' "$claude_json")

  while IFS=$'\t' read -r project name; do
    [[ -n $name ]] || continue
    if [[ ! -d $project ]]; then
      echo "warning: mcp $name (local scope of $project): project dir is gone, left alone"
    elif ((check)); then
      extra_problem "mcp $name (local scope of $project)" "not in repo (setup.sh removes it)"
    else
      prepare_cli_removal
      if ! (cd "$project" && claude mcp remove --scope local "$name" </dev/null); then
        echo "warning: mcp $name (local scope of $project): remove command failed"
      fi
      if jq -e --arg p "$project" --arg n "$name" '.projects[$p].mcpServers[$n]' "$claude_json" >/dev/null 2>&1; then
        finish_removal "mcp $name (local scope of $project)" 1
      else
        finish_removal "mcp $name (local scope of $project)" 0
      fi
    fi
  done < <(jq -r '(.projects // {}) | to_entries[] | .key as $p | (.value.mcpServers // {}) | keys[] | "\($p)\t\(.)"' "$claude_json")
}

# Succeeds if PATH matches one of the globs that follow.
keep_glob_matches() {
  local path="$1" glob
  shift
  for glob in "$@"; do
    # shellcheck disable=SC2053 # the glob is meant to match
    [[ $path == $glob ]] && return 0
  done
  return 1
}

# Succeeds if <dir>/<name> must stay: a KEEP_FILES glob or a hook the repo settings.json references.
claude_file_kept() {
  local dir="$1" name="$2"
  keep_glob_matches "$dir/$name" "${KEEP_FILES[@]}" && return 0
  [[ $dir == hooks ]] && grep -Fqs -- ".claude/hooks/$name" "$REPO/agents/claude/settings.json"
}

prune_claude_files() {
  local dir entry name kind
  if [[ -e $HOME/.mcp.json || -L $HOME/.mcp.json ]]; then
    if ((check)); then
      extra_problem "file $HOME/.mcp.json" "not in repo (setup.sh removes it)"
    else
      move_to_pruned "$HOME/.mcp.json"
      extra_done "file $HOME/.mcp.json" "moved to $moved_to"
    fi
  fi
  shopt -s nullglob
  for dir in skills commands hooks rules output-styles; do
    if [[ -L $HOME/.claude/$dir ]]; then
      echo "warning: $HOME/.claude/$dir is a link, left alone"
      continue
    fi
    [[ -d $HOME/.claude/$dir ]] || continue
    kind="${dir%s}"
    for entry in "$HOME/.claude/$dir"/*; do
      name="${entry##*/}"
      claude_file_kept "$dir" "$name" && continue
      if ((check)); then
        extra_problem "$kind $name" "not in repo (setup.sh removes it)"
      else
        move_to_pruned "$entry"
        extra_done "$kind $name" "moved to $moved_to"
      fi
    done
  done
  shopt -u nullglob
}

# Removes (or with --check reports) Claude things the repo doesn't declare.
claude_prune() {
  plugin_gone=""
  prune_plugins
  prune_marketplaces
  prune_mcp
  prune_claude_files
}

# --- pi prune ------------------------------------------------------------------

# Reads .packages of agents/pi/settings.json into pi_npm_declared / pi_git_declared (one name or
# host/path per line); pi_npm_ok / pi_git_ok become 0 if an entry can't be classified.
parse_pi_packages() {
  local source
  pi_npm_declared=""
  pi_git_declared=""
  pi_npm_ok=1
  pi_git_ok=1
  jq -e '(.packages // []) | type == "array"' "$REPO/agents/pi/settings.json" >/dev/null 2>&1 \
    || die "$REPO/agents/pi/settings.json: cannot read .packages"
  while IFS= read -r source; do
    if [[ $source =~ \.(tgz|tar\.gz)$ ]]; then
      pi_npm_ok=0 # a tarball's package name isn't in its file name
    elif [[ $source =~ ^npm:((@[^/@:]+/)?[^/@:]+)(@[^/:]+)?$ ]]; then
      pi_npm_declared+="${BASH_REMATCH[1]}"$'\n'
    elif [[ $source == npm:* ]]; then
      pi_npm_ok=0
    elif [[ $source =~ ^git:([A-Za-z0-9.-]+/[^@:]+)(@.+)?$ ]]; then
      source="${BASH_REMATCH[1]}"
      pi_git_declared+="${source%.git}"$'\n'
    else
      pi_git_ok=0
    fi
  done < <(jq -r '(.packages // [])[] | if type == "object" then (.source // "") else . end' "$REPO/agents/pi/settings.json")
}

prune_pi_npm() {
  local dir="$HOME/.pi/agent/npm" name names f extras=() left_in_json
  if [[ -L $dir ]]; then
    echo "warning: $dir is a link, left alone"
    return 0
  fi
  [[ -f $dir/package.json ]] || return 0
  if ((!pi_npm_ok)); then
    echo "warning: pi npm pruning skipped: an npm: entry in agents/pi/settings.json is not [@scope/]name[@version]"
    return 0
  fi
  names="$(jq -r '.dependencies // {} | keys[]' "$dir/package.json")" || {
    echo "warning: $dir/package.json unreadable, pi npm pruning skipped"
    return 0
  }
  while IFS= read -r name; do
    [[ -n $name ]] || continue
    grep -Fxq -- "$name" <<<"$pi_npm_declared" || extras+=("$name")
  done <<<"$names"
  ((${#extras[@]})) || return 0
  if ((check)); then
    for name in "${extras[@]}"; do extra_problem "pi npm package $name" "not in repo (setup.sh removes it)"; done
    return 0
  fi
  ensure_pruned_dir
  for f in package.json package-lock.json; do
    [[ -f $dir/$f ]] || continue
    { mkdir -p "$pruned_dir/.pi/agent/npm" && cp -- "$dir/$f" "$pruned_dir/.pi/agent/npm/$f" && cmp -s -- "$dir/$f" "$pruned_dir/.pi/agent/npm/$f"; } \
      || die "$dir/$f: could not copy to $pruned_dir, nothing removed"
  done
  for name in "${extras[@]}"; do copy_dir_to_pruned "$dir/node_modules/$name"; done
  # --legacy-peer-deps: old pi packages with conflicting peers made npm's resolver loop forever
  if ! (cd / && npm uninstall --legacy-peer-deps --prefix "$dir" "${extras[@]}" </dev/null); then
    echo "warning: pi npm uninstall failed"
  fi
  for name in "${extras[@]}"; do
    left_in_json=1
    if jq -e --arg n "$name" '(.dependencies // {}) | has($n) | not' "$dir/package.json" >/dev/null 2>&1; then left_in_json=0; fi
    finish_removal "pi npm package $name" "$left_in_json"
  done
}

prune_pi_git() {
  local base="$HOME/.pi/agent/git" root rel keep declared
  if [[ -L $base ]]; then
    echo "warning: $base is a link, left alone"
    return 0
  fi
  [[ -d $base ]] || return 0
  if ((!pi_git_ok)); then
    echo "warning: pi git pruning skipped: a package in agents/pi/settings.json is neither npm: nor git:<host>/<path>"
    return 0
  fi
  while IFS= read -r root; do
    [[ -n $root ]] || continue
    rel="${root#"$base"/}"
    keep=0
    while IFS= read -r declared; do
      [[ -n $declared ]] || continue
      # keep the declared clone, its parents, and anything inside it (e.g. a clone missing its own .git)
      [[ $declared == "$rel" || $declared == "$rel"/* || $rel == "$declared"/* ]] && keep=1
    done <<<"$pi_git_declared"
    ((keep)) && continue
    if ((check)); then
      extra_problem "pi git clone $rel" "not in repo (setup.sh removes it)"
    else
      move_to_pruned "$root"
      extra_done "pi git clone $rel" "moved to $moved_to"
    fi
  done < <(find "$base" -mindepth 1 -type d -exec test -e '{}/.git' \; -print -prune | sort)
}

prune_pi_files() {
  local dir entry name
  shopt -s nullglob
  for dir in extensions skills prompts; do
    if [[ -L $HOME/.pi/agent/$dir ]]; then
      echo "warning: $HOME/.pi/agent/$dir is a link, left alone"
      continue
    fi
    [[ -d $HOME/.pi/agent/$dir ]] || continue
    for entry in "$HOME/.pi/agent/$dir"/*; do
      name="${entry##*/}"
      keep_glob_matches "$dir/$name" "${PI_KEEP_FILES[@]}" && continue
      if ((check)); then
        extra_problem "pi ${dir%s} $name" "not in repo (setup.sh removes it)"
      else
        move_to_pruned "$entry"
        extra_done "pi ${dir%s} $name" "moved to $moved_to"
      fi
    done
  done
  shopt -u nullglob
}

# Removes (or with --check reports) pi things the repo doesn't declare.
# SETTINGS_STATE is the link_state of ~/.pi/agent/settings.json before link_pi.
pi_prune() {
  if ((!check)) && [[ $1 != ok ]]; then
    echo "warning: pi prune skipped: $HOME/.pi/agent/settings.json was not a link to the repo, so it may list packages not in agents/pi/settings.json"
    return 0
  fi
  parse_pi_packages
  prune_pi_npm
  prune_pi_git
  prune_pi_files
}

install_tools() {
  if ! command -v bili >/dev/null 2>&1; then
    npm install -g --prefix "$npm_prefix" "$BILI_PACKAGE" || die "npm install of $BILI_PACKAGE failed"
    changed=$((changed + 1))
    echo "bili: installed $BILI_PACKAGE"
  fi
}

# --- zsh plugins ---------------------------------------------------------------

zsh_share="$HOME/.local/share/zsh"

# Counts a plugin problem (never aborts: the shell config guards every source).
plugin_problem() {
  echo "$1: $2"
  if ((check)); then problems=$((problems + 1)); else left=$((left + 1)); fi
}

# Clones/updates the repos listed in zsh-plugins.txt (name|url|rev) at their pinned rev:
# ohmyzsh -> oh-my-zsh, others -> plugins/<name>.
zsh_plugins() {
  local name url rev dest head want
  command -v zsh >/dev/null 2>&1 || return 0
  export GIT_TERMINAL_PROMPT=0
  while IFS='|' read -r name url rev; do
    [[ -z $name || $name == \#* ]] && continue
    [[ -n $url && -n $rev ]] || die "$REPO/zsh-plugins.txt: bad line for $name (want name|url|rev)"
    case "$name" in
      ohmyzsh) dest="$zsh_share/oh-my-zsh" ;;
      *) dest="$zsh_share/plugins/$name" ;;
    esac
    if [[ ! -e $dest && ! -L $dest ]]; then
      if ((check)); then
        plugin_problem "$dest" "missing (setup.sh clones $url at $rev)"
      # clone -c: applied before the checkout and kept in the clone's config (Git for Windows defaults to autocrlf=true; some files are symlinks)
      elif mkdir -p "$(dirname "$dest")" \
        && git clone -q -c core.autocrlf=false -c core.eol=lf -c core.symlinks=true "$url" "$dest" </dev/null \
        && { git -c advice.detachedHead=false -C "$dest" checkout -q "$rev" </dev/null || { rm -rf "$dest" && echo "$dest: checkout of $rev failed, clone removed"; false; }; }; then
        changed=$((changed + 1))
        echo "$dest: cloned $url at $rev"
      else
        plugin_problem "$dest" "clone or checkout of $url at $rev failed"
      fi
      continue
    fi
    if [[ ! -e $dest/.git ]]; then
      plugin_problem "$dest" "exists but is not a git clone, left alone"
      continue
    fi
    head="$(git -C "$dest" rev-parse HEAD 2>/dev/null </dev/null)" || head=""
    want="$(git -C "$dest" rev-parse --verify -q "$rev^{commit}" 2>/dev/null </dev/null)" || want=""
    if [[ -n $want && $head == "$want" ]]; then
      ok=$((ok + 1))
      echo "$dest: ok"
    elif ((check)); then
      plugin_problem "$dest" "not at $rev (setup.sh updates it)"
    elif git -C "$dest" fetch -q --tags origin </dev/null && git -c advice.detachedHead=false -C "$dest" checkout -q "$rev" </dev/null; then
      changed=$((changed + 1))
      echo "$dest: updated to $rev"
    else
      plugin_problem "$dest" "fetch or checkout of $rev failed, left alone"
    fi
  done <"$REPO/zsh-plugins.txt"
}

# --- run -----------------------------------------------------------------------

((do_claude && !check)) && install_tools
((do_pi)) && pi_settings_state="$(link_state "$REPO/agents/pi/settings.json" "$HOME/.pi/agent/settings.json")"
((do_pi)) && link_pi
((do_pi)) && pi_prune "$pi_settings_state"
((do_claude)) && link_claude
((do_claude)) && claude_extras
((do_claude)) && claude_prune
((do_home)) && link_home
((do_home)) && zsh_plugins

if ((check)); then
  echo "$problems problems, $ok ok"
  ((problems == 0)) || exit 2
else
  echo "$changed changed, $ok ok, $left left alone"
  if [[ -n $pruned_dir ]]; then
    echo "pruned: removed items are saved in $pruned_dir"
    if ((snapshot_done)); then
      echo "  it holds a copy of ~/.claude.json with tokens; delete it once no longer needed"
    fi
  fi
fi
