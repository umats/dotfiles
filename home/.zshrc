typeset -U path cdpath fpath manpath

# Layout is created by setup.sh (zsh_plugins): oh-my-zsh, powerlevel10k and plugins under ~/.local/share/zsh.
zsh_dir=$HOME/.local/share/zsh

# Add plugin directories to PATH and fpath
for plugin_dir in alias-tips zsh-autosuggestions zsh-syntax-highlighting; do
  path+="$zsh_dir/plugins/$plugin_dir"
  fpath+="$zsh_dir/plugins/$plugin_dir"
done
unset plugin_dir

ZSH=$zsh_dir/oh-my-zsh
ZSH_CACHE_DIR=$HOME/.cache/oh-my-zsh
# oh-my-zsh is pinned by setup.sh; never self-update.
zstyle ':omz:update' mode disabled
plugins=(colored-man-pages docker extract gh git golang helm kubectl rsync sudo systemd uv)
# the zoxide plugin warns when zoxide is missing, so only load it where installed
(( $+commands[zoxide] )) && plugins+=(zoxide)
# fzf: Ctrl-R history, Ctrl-T file path, Alt-C cd, **<Tab> completion
(( $+commands[fzf] )) && plugins+=(fzf)
# CLIs without an oh-my-zsh plugin; oh-my-zsh puts this dir on fpath before compinit.
# shortcut: generated once, not on upgrade; delete ~/.cache/oh-my-zsh/completions/_<cmd> to refresh.
[[ -d $ZSH_CACHE_DIR/completions ]] || mkdir -p $ZSH_CACHE_DIR/completions
for cmd args in glab 'completion -s zsh' herdr 'completion zsh' infisical 'completion zsh' k9s 'completion zsh'; do
  (( $+commands[$cmd] )) && [[ ! -s $ZSH_CACHE_DIR/completions/_$cmd ]] || continue
  # a failed run leaves no file behind, so it is retried next shell
  $cmd ${=args} >| $ZSH_CACHE_DIR/completions/_$cmd 2>/dev/null || rm -f $ZSH_CACHE_DIR/completions/_$cmd
done
unset cmd args
ZSH_THEME=gentoo
[[ -r $ZSH/oh-my-zsh.sh ]] && source $ZSH/oh-my-zsh.sh

# Source plugins (alias-tips runs python3 in a preexec hook)
plugins=(
  zsh-autosuggestions/zsh-autosuggestions.plugin.zsh
  zsh-syntax-highlighting/zsh-syntax-highlighting.plugin.zsh
)
(( $+commands[python3] )) && plugins=(alias-tips/alias-tips.plugin.zsh $plugins)
for plugin in "${plugins[@]}"; do
  [[ -f "$zsh_dir/plugins/$plugin" ]] && source "$zsh_dir/plugins/$plugin"
done
unset plugin plugins

# History options should be set in .zshrc and after oh-my-zsh sourcing.
# See https://github.com/nix-community/home-manager/issues/177.
HISTSIZE="10000"
SAVEHIST="10000"

HISTFILE="$HOME/.zsh_history"
mkdir -p "$(dirname "$HISTFILE")"

# Set shell options
set_opts=(
  HIST_FCNTL_LOCK HIST_IGNORE_DUPS HIST_IGNORE_SPACE SHARE_HISTORY
  NO_APPEND_HISTORY NO_EXTENDED_HISTORY NO_HIST_EXPIRE_DUPS_FIRST
  NO_HIST_FIND_NO_DUPS NO_HIST_IGNORE_ALL_DUPS NO_HIST_SAVE_NO_DUPS
)
for opt in "${set_opts[@]}"; do
  setopt "$opt"
done
unset opt set_opts

# powerlevel10k: NixOS system copy (pinned gitstatusd) else the setup.sh clone
for p10k in /run/current-system/sw/share/zsh-powerlevel10k/powerlevel10k.zsh-theme $zsh_dir/powerlevel10k/powerlevel10k.zsh-theme; do
  [[ -r $p10k ]] && { source $p10k; break; }
done
unset p10k

[[ ! -f ~/.p10k.zsh ]] || source ~/.p10k.zsh

# wezterm shell integration
wezterm_sh=(
  /etc/profiles/per-user/${USER:-$(id -un)}/etc/profile.d/wezterm.sh
  /etc/profile.d/wezterm.sh
)
(( $+commands[wezterm] )) && wezterm_sh+=(${commands[wezterm]:A:h:h}/etc/profile.d/wezterm.sh)
for f in $wezterm_sh; do
  [[ -r $f ]] && { source $f; break; }
done
unset wezterm_sh f

if [[ -r $GHOSTTY_RESOURCES_DIR/shell-integration/zsh/ghostty-integration ]]; then
  source "$GHOSTTY_RESOURCES_DIR"/shell-integration/zsh/ghostty-integration
fi

if (( $+commands[eza] )); then
  alias -- eza='eza --git'
  alias -- la='eza -a'
  alias -- ll='eza -al'
  alias -- lla='eza -la'
  alias -- ls=eza
  alias -- lt='eza --tree'
fi
alias -- psax='ps ax | grep'
alias -- sc='source $HOME/.zshrc'

unset zsh_dir
