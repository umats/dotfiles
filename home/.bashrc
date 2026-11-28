# shellcheck shell=bash
# Git Bash on Windows only (setup.sh skips the bash files elsewhere). Modeled on .zshrc without a framework.
[[ $- == *i* ]] || return

HISTSIZE=10000
HISTFILESIZE=10000
HISTCONTROL=ignoreboth
shopt -s histappend
# append and re-read on every prompt, like zsh SHARE_HISTORY; guarded so `sc` doesn't add it twice
[[ $PROMPT_COMMAND == *'history -a'* ]] || PROMPT_COMMAND="history -a; history -n${PROMPT_COMMAND:+; $PROMPT_COMMAND}"

# subset of oh-my-zsh's git plugin
alias g=git ga='git add' gaa='git add --all' gb='git branch' gc='git commit --verbose' gco='git checkout' \
  gcb='git checkout -b' gd='git diff' gl='git pull' gp='git push' gst='git status' gsw='git switch' \
  grb='git rebase' glog='git log --oneline --decorate --graph'
alias ..='cd ..' ...='cd ../..'
alias psax='ps ax | grep'
alias sc='source ~/.bashrc'

# fzf: Ctrl-R history, Ctrl-T file path, Alt-C cd (--bash needs fzf 0.48+)
if command -v fzf >/dev/null; then eval "$(fzf --bash 2>/dev/null)"; fi
if command -v zoxide >/dev/null; then eval "$(zoxide init bash)"; fi
if command -v eza >/dev/null; then
  alias eza='eza --git' la='eza -a' ll='eza -al' lla='eza -la' ls=eza lt='eza --tree'
fi
# last: starship wraps the PROMPT_COMMAND set above
if command -v starship >/dev/null; then eval "$(starship init bash)"; fi
