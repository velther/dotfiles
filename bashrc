case $- in *i*) ;; *) return ;; esac
[ "${_dotfiles_loaded-}" = bash ] && return
_dotfiles_loaded=bash
_dotfiles_modules=${BASH_SOURCE[0]%/*}/modules
. "$_dotfiles_modules/env"
. "$_dotfiles_modules/aliases"
. "$_dotfiles_modules/config"
[ ! -r "${XDG_CONFIG_HOME:-$HOME/.config}/dotfiles/shell.local" ] ||
    . "${XDG_CONFIG_HOME:-$HOME/.config}/dotfiles/shell.local"
_dotfiles_clean_path
unset _dotfiles_modules
