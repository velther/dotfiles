#!/bin/bash
set -eu
repo=$(cd -- "$(dirname -- "${BASH_SOURCE[0]}")/.." && pwd -P)
tmp=$(mktemp -d "/tmp/dotfiles-test.XXXXXXXX")
export TMPDIR=$tmp
trap 'rm -rf -- "$tmp"' EXIT
shell_bash=${BASH_UNDER_TEST:-/bin/bash}
socket=$tmp/tmux.sock
export HOME=$tmp/home XDG_CONFIG_HOME=$tmp/config XDG_STATE_HOME=$tmp/state
export XDG_CACHE_HOME=$tmp/cache XDG_DATA_HOME=$tmp/data ZDOTDIR=$tmp/zsh
export GIT_CONFIG_NOSYSTEM=1 BASH_SILENCE_DEPRECATION_WARNING=1
unset BASH_ENV ENV SSH_CONNECTION SSH_CLIENT SSH_TTY TMUX VIMINIT EXINIT
unset GIT_DIR GIT_WORK_TREE GIT_COMMON_DIR GIT_CONFIG GIT_CONFIG_GLOBAL GIT_CONFIG_COUNT GIT_CONFIG_PARAMETERS
mkdir "$HOME" "$XDG_CONFIG_HOME" "$ZDOTDIR"

fail() { printf 'FAIL: %s\n' "$*" >&2; exit 1; }
snapshot() {
    (cd "$1"
    find . -print | LC_ALL=C sort
    find . -type f -exec cksum {} \; | LC_ALL=C sort
    find . -type l -exec ls -ld {} \; | LC_ALL=C sort)
}

cd "$tmp"
mkdir "$tmp/linux-bin"
cat > "$tmp/linux-bin/uname" <<'MOCK'
#!/bin/sh
case $1 in -s) echo Linux ;; -m) echo aarch64 ;; *) exit 1 ;; esac
MOCK
chmod +x "$tmp/linux-bin/uname"
PATH="$tmp/linux-bin:$PATH" "$repo/install.sh" --components tmux --dry-run > "$tmp/linux.plan"
grep -q 'Linux/aarch64 (tmux)' "$tmp/linux.plan"
for profile in minimal server full; do
    "$repo/install.sh" --profile "$profile" --dry-run > "$tmp/$profile.plan"
done
! grep -q 'tmux.conf' "$tmp/minimal.plan" || fail 'minimal profile'
grep -q 'tmux.conf' "$tmp/server.plan"
! grep -q '.zshrc' "$tmp/server.plan" || fail 'server profile'
grep -q '.zshrc' "$tmp/full.plan"
[ -z "$(ls -A "$HOME")$(ls -A "$XDG_CONFIG_HOME")$(ls -A "$ZDOTDIR")" ] || fail 'fresh dry-run mutated files'
"$repo/install.sh" --profile full > "$tmp/fresh-install"
[ -L "$HOME/.tmux.conf" ] && [ -L "$XDG_CONFIG_HOME/git/ignore" ]
[ -f "$ZDOTDIR/.zshrc" ] && [ -f "$HOME/.profile" ]
[ "$(git config --get push.default)" = current ] || fail 'default push behavior'

# Existing startup and Git configuration use a second isolated home.
export HOME=$tmp/existing XDG_CONFIG_HOME=$tmp/existing-config ZDOTDIR=$tmp/existing-zsh
mkdir -p "$HOME/.local/openssh/bin" "$XDG_CONFIG_HOME/git" "$XDG_CONFIG_HOME/dotfiles" "$ZDOTDIR"
printf '%s\n' 'export PROFILE_SENTINEL=yes' '. "$HOME/.bashrc"' '. ~/dotfiles/.bashrc' '. ./dotfiles/.bashrc' '. ./dotfiles/.bashrc' > "$HOME/.bash_login"
printf '%s\n' 'export RC_SENTINEL=yes' > "$HOME/.bashrc"
printf '%s\n' 'export ZSH_SENTINEL=yes' > "$ZDOTDIR/.zshrc"
printf '%s\n' 'existing tmux content' > "$HOME/.tmux.conf"
printf '%s\n' '[push]' '    default = simple' > "$HOME/.gitconfig"
printf '%s\n' 'local-ignore' > "$XDG_CONFIG_HOME/git/ignore"
cat > "$XDG_CONFIG_HOME/dotfiles/shell.local" <<'LOCAL'
PATH="$HOME/.local/openssh/bin:.:./node_modules/.bin:$PATH"
DOTFILES_OVERRIDE_TEST=loaded
LOCAL
printf '#!/bin/sh\nexit 0\n' > "$HOME/.local/openssh/bin/ssh"
chmod +x "$HOME/.local/openssh/bin/ssh"
snapshot "$tmp" > "$tmp/../${tmp##*/}.before"
before=$tmp/../${tmp##*/}.before
trap 'rm -rf -- "$tmp"; rm -f -- "$before"' EXIT
if "$repo/install.sh" --profile full >/dev/null 2>&1; then fail 'unmanaged tmux conflict'; fi
snapshot "$tmp" | diff -u "$before" -
"$repo/install.sh" --profile full --replace --dry-run >/dev/null
snapshot "$tmp" | diff -u "$before" -
"$repo/install.sh" --profile full --replace > "$tmp/install.log"
backup=$(sed -n 's/^Manual recovery files: //p' "$tmp/install.log")
[ "$(find "$backup" -prune -perm 0700 -print)" = "$backup" ] || fail 'backup permissions'
entry=$(awk -F '\t' -v file="$HOME/.tmux.conf" '$2 == file { print $1 }' "$backup/paths")
[ "$(cat "$backup/$entry")" = 'existing tmux content' ] || fail 'backup bytes'
[ ! -e "$HOME/.bash_profile" ] || fail 'shadowing login profile'
[ "$(git config --get push.default)" = simple ] || fail 'explicit push default'
[ "$(cat "$XDG_CONFIG_HOME/git/ignore")" = local-ignore ] || fail 'existing ignore'
snapshot "$tmp" > "$before"
"$repo/install.sh" --profile full | grep -q 'Already installed.'
snapshot "$tmp" | diff -u "$before" -
[ "$(grep -c ' # dotfiles:bash$' "$HOME/.bashrc")" -eq 1 ]
[ "$(grep -c ' # dotfiles:bash$' "$HOME/.bash_login")" -eq 1 ]
if grep -Fxq -e '. ~/dotfiles/.bashrc' -e '. ./dotfiles/.bashrc' "$HOME/.bash_login"; then
    fail 'legacy Bash hooks remain'
fi
grep -Fxq '. "$HOME/.bashrc"' "$HOME/.bash_login"
# Run outside HOME with a fresh process and check both output streams.
(cd "$tmp"; "$shell_bash" --login -c 'printf "%s:%s" "$PROFILE_SENTINEL" only') \
    > "$tmp/bash-login.stdout" 2> "$tmp/bash-login.stderr"
[ "$(cat "$tmp/bash-login.stdout")" = yes:only ] || fail 'non-interactive login stdout'
[ ! -s "$tmp/bash-login.stderr" ] || fail 'non-interactive login stderr'

# An approved legacy migration preserves the ignore path and backs up the link.
(
    export HOME=$tmp/legacy XDG_CONFIG_HOME=$tmp/legacy-config
    mkdir "$HOME"
    ln -s "$repo/.gitconfig" "$HOME/.gitconfig"
    printf 'legacy-ignore\n' > "$HOME/.gitignore"
    if "$repo/install.sh" --components git >/dev/null 2>&1; then fail 'legacy symlink conflict'; fi
    "$repo/install.sh" --components git --replace > "$tmp/legacy.log"
    legacy_backup=$(sed -n 's/^Manual recovery files: //p' "$tmp/legacy.log")
    [ "$(readlink "$legacy_backup/0")" = "$repo/.gitconfig" ]
    [ "$(git config --get core.excludesfile)" = "$HOME/.gitignore" ]
    [ "$(cat "$HOME/.gitignore")" = legacy-ignore ]
)

# Source hooks must quote a checkout path containing spaces and apostrophes.
(
    export HOME=$tmp/quoted-home XDG_CONFIG_HOME=$tmp/quoted-config
    quoted_repo="$tmp/checkout's space"
    mkdir "$HOME" "$quoted_repo"
    cp "$repo/install.sh" "$repo/.bashrc" "$repo/bashrc" "$quoted_repo/"
    cp -R "$repo/modules" "$quoted_repo/"
    "$quoted_repo/install.sh" --components bash >/dev/null
    [ "$(BASH_ENV="$HOME/.bashrc" "$shell_bash" -c 'printf only' 2>&1)" = only ]
    "$shell_bash" -n "$HOME/.bashrc"
    "$shell_bash" --norc -ic '. "$HOME/.bashrc"; test "$_dotfiles_loaded" = bash' \
        > "$tmp/quoted.log" 2>&1 || { cat "$tmp/quoted.log"; fail 'quoted checkout'; }
)

# An injected installation error must leave already-applied changes recoverable.
(
    export HOME=$tmp/partial ZDOTDIR=$tmp/partial XDG_CONFIG_HOME=$tmp/partial-config
    mkdir -p "$HOME" "$tmp/fail-bin"
    printf 'original\n' > "$HOME/.bashrc"
    cat > "$tmp/fail-bin/mv" <<'MOCK'
#!/bin/sh
for last do :; done
case $last in */.profile) exit 72 ;; esac
exec /bin/mv "$@"
MOCK
    chmod +x "$tmp/fail-bin/mv"
    if PATH="$tmp/fail-bin:$PATH" "$repo/install.sh" --components bash > "$tmp/partial.log" 2>&1; then
        fail 'injected failure succeeded'
    fi
    partial_backup=$(sed -n 's/^Manual recovery files: //p' "$tmp/partial.log")
    [ "$(cat "$partial_backup/0")" = original ]
    [ ! -e "$HOME/.profile" ]
    [ -z "$(find "$HOME" -name '.dotfiles-stage.*' -print)" ]
    cp -p "$partial_backup/0" "$HOME/.bashrc"
    [ "$(cat "$HOME/.bashrc")" = original ]
)

# Restore a dangling link after a later component file fails to install.
(
    export HOME=$tmp/dangling XDG_CONFIG_HOME=$tmp/dangling-config
    mkdir -p "$HOME" "$tmp/fail-vim-bin"
    ln -s './missing/old-vimrc' "$HOME/.vimrc"
    cat > "$tmp/fail-vim-bin/mv" <<'MOCK'
#!/bin/sh
for last do :; done
case $last in */solarized.vim) exit 72 ;; esac
exec /bin/mv "$@"
MOCK
    chmod +x "$tmp/fail-vim-bin/mv"
    if PATH="$tmp/fail-vim-bin:$PATH" "$repo/install.sh" --components vim --replace \
        > "$tmp/dangling.log" 2>&1; then
        fail 'injected Vim failure succeeded'
    fi
    dangling_backup=$(sed -n 's/^Manual recovery files: //p' "$tmp/dangling.log")
    [ "$(readlink "$HOME/.vimrc")" = "$repo/.vim/vimrc" ]
    [ "$(readlink "$dangling_backup/0")" = './missing/old-vimrc' ]
    grep -Fxq "$(printf 'new\t%s' "$HOME/.vim/colors/solarized.vim")" "$dangling_backup/paths"
    [ ! -e "$HOME/.vim/colors/solarized.vim" ] && [ ! -L "$HOME/.vim/colors/solarized.vim" ]
    mv "$HOME/.vimrc" "$dangling_backup/displaced-vimrc"
    cp -pPR -- "$dangling_backup/0" "$HOME/.vimrc"
    [ -L "$HOME/.vimrc" ] && [ ! -e "$HOME/.vimrc" ]
    [ "$(readlink "$HOME/.vimrc")" = './missing/old-vimrc' ]
)

# PTYs avoid job-control warnings from interactive shells without a terminal.
if command -v python3 >/dev/null 2>&1; then
    mkdir "$tmp/prompt-pty"
    git -C "$tmp/prompt-pty" init -q
    git -C "$tmp/prompt-pty" symbolic-ref HEAD refs/heads/feature/percent%F
    python3 "$repo/tests/shell-pty.py" "$shell_bash" "$tmp/prompt-pty"
else
    printf 'SKIP PTY tests (python3 unavailable)\n'
fi
output=$(SSH_CONNECTION=test BASH_ENV="$repo/.bashrc" "$shell_bash" -c 'printf only' 2>&1)
[ "$output" = only ] || fail 'non-interactive Bash output'
if command -v zsh >/dev/null 2>&1; then
    output=$(SSH_CONNECTION=test zsh -fc '. "$1"; printf only' zsh "$repo/.zshrc" 2>&1)
    [ "$output" = only ] || fail 'non-interactive Zsh output'
else
    printf 'SKIP Zsh (unavailable)\n'
fi

mkdir "$tmp/work"
cd "$tmp/work"
git init -q
git symbolic-ref HEAD refs/heads/feature/slash
. "$repo/modules/git"
. "$repo/modules/aliases"
prompt() { __prompt_git W B C Y O R; }
[ "$(prompt)" = 'W(Cfeature/slashW)' ]
filename=$'-literal * [name]\nnext'
printf 'tracked\n' > "$filename"
gau
[ "$(prompt)" = 'W(Yfeature/slashW)' ]
git -c user.name=Fixture -c user.email=fixture@example.invalid commit -qm initial
cp .git/index "$tmp/index"
touch -r .git/index "$tmp/index.stamp"
[ "$(prompt)" = 'W(Cfeature/slashW)' ]
printf 'dirty\n' >> "$filename"
[ "$(prompt)" = 'W(Ofeature/slashW)' ]
touch untracked
[ "$(prompt)" = 'W(Rfeature/slashW)' ]
[ "$(DOTFILES_GIT_UNTRACKED=0 prompt)" = 'W(Ofeature/slashW)' ]
cmp .git/index "$tmp/index"
[ ! .git/index -nt "$tmp/index.stamp" ] && [ ! "$tmp/index.stamp" -nt .git/index ] || fail 'index mtime'
gam
[ "$(DOTFILES_GIT_UNTRACKED=0 prompt)" = 'W(Yfeature/slashW)' ]
git checkout -q --detach
case $(prompt) in 'W{B'???????'W}') ;; *) fail 'detached prompt' ;; esac
rm -- "$filename" untracked
grm >/dev/null
[ -z "$(git ls-files)" ]
gau
cd "$tmp"
[ -z "$(prompt)" ]

if command -v vim >/dev/null 2>&1; then
    mkdir "$tmp/vim-work" "$tmp/vim-bin"
    cd "$tmp/vim-work"
    printf 'line without final newline' > test.json
    cp test.json "$tmp/vim-original"
    printf 'line with final newline\n' > test.md
    cp test.md "$tmp/markdown-original"
    printf '" vim: set ts=7:\n' > modeline.txt
    printf 'let g:project_loaded = 1\n' > .vimrc
    cat > "$tmp/vim-bin/sudo" <<'MOCK'
#!/bin/sh
[ "$#" -eq 3 ] && [ "$1" = tee ] && [ "$2" = -- ] || exit 90
printf '%s' "$3" > "$MOCK_VIM_PATH"
cat > "$MOCK_VIM_BODY"
exit "${MOCK_VIM_STATUS:-0}"
MOCK
    chmod +x "$tmp/vim-bin/sudo"
    export MOCK_VIM_PATH=$tmp/write-path MOCK_VIM_BODY=$tmp/write-body
    if ! PATH="$tmp/vim-bin:$PATH" vim -n --not-a-term -i NONE -V1"$tmp/vim.log"         -S "$repo/tests/vim.vim" > "$tmp/vim.stdout" 2>&1; then
        cat "$tmp/vim.stdout" "$tmp/vim.log" >&2
        if [ -f "$HOME/vim-errors" ]; then cat "$HOME/vim-errors" >&2; fi
        fail 'Vim checks'
    fi
    cmp test.json "$tmp/vim-original"
    cmp test.md "$tmp/markdown-original"
    [ -n "$(find "$HOME/.vim-dotfiles/undo" -type f -print)" ] || fail 'persistent undo'
    [ "$(cat "$MOCK_VIM_PATH")" = "$(pwd -P)/"$'$test ! % # | * name\'s' ] || fail "privileged write escaping: $(cat "$MOCK_VIM_PATH")"
    [ "$(cat "$MOCK_VIM_BODY")" = elevated ] || fail 'privileged write body'
else
    printf 'SKIP Vim (unavailable)\n'
fi

if command -v tmux >/dev/null 2>&1; then
    cd "$tmp"
    trap 'tmux -S "$socket" kill-server 2>/dev/null || :; rm -rf -- "$tmp"; rm -f -- "$before"' EXIT
    tmux -S "$socket" -f "$HOME/.tmux.conf" new-session -d -s fixture -c "$tmp/work" /bin/sh
    [ "$(tmux -S "$socket" show-options -gv prefix)" = C-b ]
    [ "$(tmux -S "$socket" show-options -gv mode-keys)" = vi ]
    tmux -S "$socket" list-keys -T prefix | grep -q 'split-window.*pane_current_path'
    tmux -S "$socket" list-keys -T prefix | grep -q 'new-window.*pane_current_path'
    tmux -S "$socket" split-window -c '#{pane_current_path}' /bin/sh
    [ "$(tmux -S "$socket" display-message -p '#{pane_current_path}')" = "$(cd "$tmp/work" && pwd -P)" ]
    term=$(tmux -S "$socket" show-options -gv default-terminal)
    if command -v infocmp >/dev/null 2>&1; then infocmp "$term" >/dev/null; fi
    tmux -S "$socket" kill-server
else
    printf 'SKIP tmux (unavailable)\n'
fi
printf 'PASS local smoke tests (%s)\n' "$("$shell_bash" --version | head -1)"
