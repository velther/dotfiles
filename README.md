# Dotfiles

A small Bash, Zsh, Git, Vim, and tmux setup for macOS Monterey and Debian 13
(DietPi). Keep the checkout at a stable path because startup hooks, Git includes,
and configuration symlinks refer to it.

## Install

Run the installer as your own user. It detects Darwin or Linux and reports the
architecture. Packages are managed separately. The Git component requires Git.

| Profile | Components |
| --- | --- |
| `minimal` (default) | Bash, Git |
| `server` | Bash, Git, Vim, tmux |
| `full` | Bash, Zsh, Git, Vim, tmux |

```sh
./install.sh --profile server --dry-run
./install.sh --profile server
./install.sh --components zsh,vim --dry-run
```

`--components` takes a comma-separated list and replaces the profile preset.
Dry-run reports changes and conflicts without writing files. Read the plan before
approving a replacement. If you want to adopt the listed unmanaged files,
preview with `--replace --dry-run` and apply with `--replace`. To approve only a
subset, use component selection. A regular startup file is augmented in place.
An unmanaged symlink that would need editing requires `--replace`.

Bash gets one hook in `~/.bashrc` and one in the existing readable
`~/.bash_profile` or `~/.bash_login`, falling back to `~/.profile`.
The interactive configuration loads once, including when a login file sources
`~/.bashrc`. Zsh uses `${ZDOTDIR:-$HOME}/.zshrc`. Existing startup code runs
first. An early return in that code can prevent an appended hook from running.

Git adds a shared include before the user's existing global settings. Explicit
preferences retain precedence. The installer supplies `push.default=current`
when the effective configuration has no setting. An existing global ignore
file or configured ignore path is kept. For a fresh Git setup it links the
repo's ignore rules at Git's XDG default ignore path. Keep Git identity,
credential helpers, and signing settings in your machine-local Git config.

## Local shell and terminal settings

Put machine settings in `${XDG_CONFIG_HOME:-$HOME/.config}/dotfiles/shell.local`.
Bash and Zsh load it after shared interactive settings. For a machine with local
OpenSSH, use your existing startup setup or put this in that local file.

```sh
export PATH="$HOME/.local/openssh/bin:$PATH"
```

The shared PATH cleanup preserves absolute entries in search order and removes
duplicates, empty entries, and relative entries. UTF-8 selection honors
`LC_ALL` and `LC_CTYPE` when explicitly set. An `[ssh]` prompt marker
identifies the shell's inherited SSH context, including inside a persistent
tmux pane. To skip untracked scans in large Git repositories, add
`DOTFILES_GIT_UNTRACKED=0` to the local file.

The Git shell aliases include `g` (status), `gam` (stage modified files),
`gau` (stage untracked files), and `grm` (stage deletions).
Vim keeps Solarized Dark, `,ss` for trailing whitespace, and `,W` for an
explicit privileged write using the machine's `sudo` and `tee`. The latter
leaves the buffer modified so the external write never masquerades as a
normal Vim save. Vim uses private `~/.vim-dotfiles` directories for runtime
files and Vim history. A pre-existing runtime directory needs mode 0700 before
the configuration uses it.

The tmux configuration targets 3.2 and later, with Debian 3.5a as the acceptance
target. The prefix is `C-b`. After the prefix, `h/j/k/l` select panes and
`c`, `"`, and `%` open windows or splits in the active pane's directory.
Test `infocmp "$TERM"` both inside tmux and on SSH destinations reached from
inside tmux. The config prefers `tmux-256color` and tries `screen-256color`
when the preferred terminfo entry is missing. Where the outer terminal is
known to support RGB, add a matching entry to `~/.tmux.local.conf`, such as
`set -as terminal-features ',xterm-kitty:RGB'` for that terminal.

## Manual recovery

Every installation that changes files prints a private
`~/.dotfiles-backup.XXXXXXXX` directory. Its `paths` file records each
prepared change as a backup number or `new`, a tab, and the destination.
The installer backs up each existing file or symlink before atomically
replacing it. A failure can leave completed changes in place and may leave an
entry for a change that never took effect.

1. Keep your current shell open. Inspect the listed paths from bottom to top
   and check whether each install action took effect. For a numbered entry,
   compare a regular destination with its backup using `cmp -s`, or compare raw
   symlink targets using `readlink` on both paths. An unchanged original needs
   no restoration. For a `new` entry, a path absent even as a dangling symlink
   needs no action. If the current path differs from both the original and the
   expected installed file, save it separately and inspect it before restoring.
2. For a numbered entry, move the current destination aside if it exists,
   including a dangling symlink. Restore the original with
   `cp -pPR -- "$backup/NUMBER" "$destination"`. Keep both versions if you edited
   the destination after installation, and merge your edits manually.
3. For a `new` entry, remove the destination only if it still matches what the
   installer created and has no subsequent user changes. Remove any empty
   parent directories created by the install if desired. Preserve local
   overrides and runtime history.
4. Open a new login and check startup and Git settings before closing the
   original shell.

Stage 1 has manual recovery. It does not provide an automated uninstall or
transaction-wide rollback.

## Isolated tests and benchmark

```sh
./tests/smoke.sh
BASH_UNDER_TEST=/path/to/bash-5.2 ./tests/smoke.sh
python3 tests/benchmark-prompt.py --directory /path/on/microsd
```

The smoke harness uses a temporary HOME and XDG directories, a simulated
privileged write, and a private tmux socket when tmux is installed. Python 3
enables PTY checks and runs the benchmark. It is a test tool only.

Run the benchmark from a checkout containing the approved baseline commit
`bcd2d5d727f7327133c419742b5cec4f2a515934`. Choose a directory on the microSD,
not a RAM-backed temporary filesystem. It creates separate disposable
fixtures for each implementation, measures p50 and p95 for clean, dirty, and
untracked-heavy states, and checks index bytes plus modification and change
timestamps. An index change by the new prompt fails the benchmark. Compare
p50 against legacy and use a 30% p95 reduction as the optimization target.
