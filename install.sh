#!/bin/bash
set -eu

usage() {
    cat <<'HELP'
Usage: ./install.sh [--profile minimal|server|full]
                    [--components bash,zsh,git,vim,tmux]
                    [--dry-run] [--replace]
Explicit components replace the profile preset. The default profile is minimal.
--replace explicitly approves replacement of unmanaged files listed by dry-run.
HELP
}

die() { printf 'dotfiles: %s\n' "$*" >&2; exit 1; }

profile=minimal
selection=
dry_run=0
replace=0
while [ "$#" -gt 0 ]; do
    case $1 in
        --profile|--components)
            [ "$#" -ge 2 ] && [ -n "$2" ] || die "$1 requires a value"
            if [ "$1" = --profile ]; then profile=$2; else selection=$2; fi
            shift ;;
        --dry-run) dry_run=1 ;;
        --replace) replace=1 ;;
        -h|--help) usage; exit 0 ;;
        *) die "unknown argument $1" ;;
    esac
    shift
done
case $profile in
    minimal) preset=bash,git ;;
    server) preset=bash,git,vim,tmux ;;
    full) preset=bash,zsh,git,vim,tmux ;;
    *) die "unknown profile $profile" ;;
esac
selection=${selection:-$preset}
case $selection in ,*|*,|*,,*) die 'empty component' ;; esac
IFS=, read -r -a components <<< "$selection"
for component in "${components[@]}"; do
    case $component in bash|zsh|git|vim|tmux) ;; *) die "unknown component $component" ;; esac
done
selected() { [[ ,$selection, == *,"$1",* ]]; }

platform=$(uname -s)
case $platform in Darwin|Linux) ;; *) die "unsupported platform $platform" ;; esac
repo=$(cd -P -- "$(dirname -- "${BASH_SOURCE[0]}")" && pwd -P)
config_home=${XDG_CONFIG_HOME:-$HOME/.config}
zsh_home=${ZDOTDIR:-$HOME}
for path in "$repo" "$HOME" "$config_home" "$zsh_home"; do
    case $path in /*) ;; *) die "expected an absolute path: $path" ;; esac
    case $path in *$'\n'*|*$'\r'*|*$'\t'*) die 'line breaks and tabs in configuration paths are unsupported' ;; esac
done
[ -d "$HOME" ] || die 'HOME must already exist'

exists() { [ -e "$1" ] || [ -L "$1" ]; }
shell_quote() { printf '%q' "$1"; }

count=0
conflicts=0
plan() {
    local kind=$1 target=$2 value=$3 parent physical
    if [ "$kind" = link ] && [[ "$target" -ef "$value" ]] && [ -f "$target" ]; then
        return
    fi
    if [ -e "$target" ] && [ ! -f "$target" ]; then
        printf 'Blocked (not a regular file): %s\n' "$target" >&2
        conflicts=1
        return
    fi
    if exists "$target" && { [ "$kind" = link ] || [ "$kind" = replace-hook ] || [ -L "$target" ]; }; then
        if [ "$replace" -eq 0 ]; then
            printf 'Conflict (requires --replace): %s\n' "$target" >&2
            conflicts=1
            return
        fi
    fi
    parent=${target%/*}
    while ! exists "$parent"; do parent=${parent%/*}; parent=${parent:-/}; done
    physical=$(cd -P -- "$parent" && pwd -P) || die "cannot access $parent"
    case $physical/ in "$repo/"*) die "installation target is inside the checkout: $target" ;; esac
    if exists "$target"; then
        printf 'Back up and update %s\n' "$target"
    else
        printf 'Create %s\n' "$target"
    fi
    kinds[count]=$kind
    targets[count]=$target
    values[count]=$value
    count=$((count + 1))
}

legacy_tilde_hook='. ~/dotfiles/.bashrc'
legacy_relative_hook='. ./dotfiles/.bashrc'

plan_hook() {
    local target=$1 entry=$2 label=$3 line kind=hook markers legacy=0
    line="case \$- in *i*) . $(shell_quote "$repo/$entry") ;; esac # dotfiles:$label"
    if [ -f "$target" ]; then
        markers=$(awk -v label="$label" '$0 ~ (" # dotfiles:" label "$") { n++ } END { print n+0 }' "$target")
        if [[ $label == bash ]] && grep -Fxq -e "$legacy_tilde_hook" -e "$legacy_relative_hook" "$target"; then
            legacy=1
        fi
        if [ "$markers" -eq 1 ] && [ "$legacy" -eq 0 ] && grep -Fxq "$line" "$target"; then return; fi
        if [ "$markers" -gt 0 ] && ! grep -Fxq "$line" "$target"; then kind=replace-hook; fi
    fi
    plan "$kind" "$target" "$line"
}

printf 'dotfiles on %s/%s (%s)\n' "$platform" "$(uname -m)" "$selection"
if selected bash; then
    login_rc=$HOME/.profile
    for candidate in "$HOME/.bash_profile" "$HOME/.bash_login"; do
        if [ -f "$candidate" ] && [ -r "$candidate" ]; then login_rc=$candidate; break; fi
    done
    plan_hook "$HOME/.bashrc" .bashrc bash
    plan_hook "$login_rc" .bashrc bash
fi
if selected zsh; then plan_hook "$zsh_home/.zshrc" .zshrc zsh; fi

if selected git; then
    command -v git >/dev/null 2>&1 || die 'the Git component requires git'
    # Resolve global defaults outside any project, using standard global paths.
    unset GIT_CONFIG GIT_CONFIG_GLOBAL GIT_CONFIG_COUNT GIT_CONFIG_PARAMETERS GIT_DIR GIT_WORK_TREE GIT_COMMON_DIR
    git_global=$HOME/.gitconfig
    if ! [[ "$git_global" -ef "$repo/.gitconfig" ]] && exists "$config_home/git/config"; then
        git_global=$config_home/git/config
    fi
    for candidate in "$config_home/git/config" "$HOME/.gitconfig"; do
        if [ -f "$candidate" ]; then
            git config --file "$candidate" --name-only --list >/dev/null || die "invalid Git config: $candidate"
        fi
    done
    git -C / config --name-only --list >/dev/null || die 'could not read effective Git configuration'
    git_push_default=0
    if ! git -C / config --get push.default >/dev/null; then git_push_default=1; fi
    git_ignore=
    if ! git -C / config --get core.excludesfile >/dev/null; then
        if [[ "$HOME/.gitconfig" -ef "$repo/.gitconfig" ]] && [ -f "$HOME/.gitignore" ]; then
            git_ignore=$HOME/.gitignore
        elif ! exists "$config_home/git/ignore"; then
            plan link "$config_home/git/ignore" "$repo/.gitignore"
        fi
    fi
    if [ ! -f "$git_global" ] ||
        ! git config --file "$git_global" --get-all include.path | grep -Fxq "$repo/.gitconfig"; then
        plan git "$git_global" "$repo/.gitconfig"
    fi
fi

if selected vim; then
    vimrc=$HOME/.vim/vimrc
    if exists "$HOME/.vimrc"; then vimrc=$HOME/.vimrc; fi
    plan link "$vimrc" "$repo/.vim/vimrc"
    plan link "$HOME/.vim/colors/solarized.vim" "$repo/.vim/colors/solarized.vim"
fi

if selected tmux; then
    tmux_conf=$HOME/.tmux.conf
    if ! exists "$tmux_conf" && exists "$config_home/tmux/tmux.conf"; then
        tmux_conf=$config_home/tmux/tmux.conf
    fi
    plan link "$tmux_conf" "$repo/.tmux.conf"
fi

[ "$conflicts" -eq 0 ] || die 'resolve the listed conflicts before installing'
[ "$dry_run" -eq 0 ] || exit 0
if [ "$count" -eq 0 ]; then printf 'Already installed.\n'; exit 0; fi

umask 077
backup=$(mktemp -d "$HOME/.dotfiles-backup.XXXXXXXX")
printf 'Manual recovery files: %s\n' "$backup"
stage=
cleanup() {
    local result=$?
    if [ -n "$stage" ]; then rm -rf -- "$stage"; fi
    if [ "$result" -ne 0 ]; then
        printf 'Installation stopped. See the README and %s for recovery.\n' "$backup" >&2
    fi
    return "$result"
}
trap cleanup EXIT
trap 'exit 1' HUP INT TERM

for ((i = 0; i < count; i++)); do
    kind=${kinds[i]}
    target=${targets[i]}
    value=${values[i]}
    parent=${target%/*}
    mkdir -p -- "$parent"
    stage=$(mktemp -d "$parent/.dotfiles-stage.XXXXXXXX")
    staged=$stage/file
    if exists "$target"; then
        cp -pPR -- "$target" "$backup/$i"
        printf '%s\t%s\n' "$i" "$target" >> "$backup/paths"
    else
        printf 'new\t%s\n' "$target" >> "$backup/paths"
    fi
    case $kind in
        link) ln -s -- "$value" "$staged" ;;
        hook|replace-hook)
            if [ -f "$target" ]; then
                cp -pL -- "$target" "$staged"
                label=${value##*# dotfiles:}
                awk -v label="$label" -v tilde="$legacy_tilde_hook" -v relative="$legacy_relative_hook" '
                    $0 ~ (" # dotfiles:" label "$") { next }
                    label == "bash" && ($0 == tilde || $0 == relative) { next }
                    { print }
                ' "$target" > "$staged"
            fi
            printf '\n%s\n' "$value" >> "$staged"
            ;;
        git)
            if [ -f "$target" ] && ! [[ "$target" -ef "$value" ]]; then
                cp -pL -- "$target" "$staged"
                : > "$staged"
            fi
            # Prepend defaults so explicit configuration in this file wins.
            git config --file "$staged" --add include.path "$value"
            if [ "$git_push_default" -eq 1 ]; then
                git config --file "$staged" --add push.default current
            fi
            if [ -n "$git_ignore" ]; then
                git config --file "$staged" --add core.excludesfile "$git_ignore"
            fi
            if [ -f "$target" ] && ! [[ "$target" -ef "$value" ]]; then
                printf '\n' >> "$staged"
                cat -- "$target" >> "$staged"
            fi
            ;;
    esac
    mv -f -- "$staged" "$target"
    rmdir -- "$stage"
    stage=
done
