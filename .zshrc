case $- in *i*) ;; *) return ;; esac
[ "${_dotfiles_loaded-}" = zsh ] && return
_dotfiles_loaded=zsh
_dotfiles_modules=${${(%):-%N}:A:h}/modules

autoload -Uz up-line-or-beginning-search down-line-or-beginning-search
zle -N up-line-or-beginning-search
zle -N down-line-or-beginning-search

[[ -n "${key[Up]}"   ]] && bindkey -- "${key[Up]}"   up-line-or-beginning-search
[[ -n "${key[Down]}" ]] && bindkey -- "${key[Down]}" down-line-or-beginning-search

autoload -Uz promptinit
promptinit

if (( ! $+functions[compdef] )); then
    autoload -Uz compinit
    compinit -i -D
fi

. "$_dotfiles_modules/env"
. "$_dotfiles_modules/aliases"
. "$_dotfiles_modules/zconfig"
[ ! -r "${XDG_CONFIG_HOME:-$HOME/.config}/dotfiles/shell.local" ] ||
    . "${XDG_CONFIG_HOME:-$HOME/.config}/dotfiles/shell.local"
_dotfiles_clean_path
unset _dotfiles_modules
