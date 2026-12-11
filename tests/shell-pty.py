"""Exercise installed interactive startup files with a real terminal."""
import errno
import os
import pty
import select
import shutil
import signal
import sys
import time


def interact(argv, command, **environment):
    pid, fd = pty.fork()
    if pid == 0:
        os.execvpe(argv[0], argv, dict(os.environ, TERM="xterm", **environment))
    output = bytearray()
    sent = False
    deadline = time.monotonic() + 15
    try:
        while time.monotonic() < deadline:
            if not select.select([fd], [], [], 0.1)[0]:
                continue
            try:
                chunk = os.read(fd, 4096)
            except OSError as error:
                if error.errno == errno.EIO:
                    break
                raise
            if not chunk:
                break
            output.extend(chunk)
            if not sent and b" $ " in output:
                os.write(fd, (command + "\nexit\n").encode())
                sent = True
        else:
            os.kill(pid, signal.SIGKILL)
            raise AssertionError(f"Shell startup timed out: {output!r}")
    finally:
        os.close(fd)
        _, status = os.waitpid(pid, 0)
    assert status == 0 and sent, (argv, status, output)
    return bytes(output)


verify = (
    'test "$DOTFILES_OVERRIDE_TEST" = loaded'
    ' && test "$(command -v ssh)" = "$HOME/.local/openssh/bin/ssh"'
    ' && case ":$PATH:" in *:.:*|*:./node_modules/.bin:*) false;; *) true;; esac'
    ' && printf "\\n%s%s\\n" SHELL_ OK'
)
for args, startup in (
    (["--login", "-i"], 'test "$PROFILE_SENTINEL:$RC_SENTINEL" = yes:yes'),
    (["-i"], 'test "$RC_SENTINEL" = yes'),
):
    output = interact([sys.argv[1], *args], startup + " && " + verify)
    assert b"\r\nSHELL_OK\r\n" in output and b"[ssh]" not in output, output

os.chdir(sys.argv[2])
output = interact([sys.argv[1], "-i"], verify, SSH_CONNECTION="fixture")
assert b"[ssh]" in output and b"\x1b[0;36mfeature/percent%F" in output, output

zsh = shutil.which("zsh")
if zsh:
    output = interact(
        [zsh, "-i"],
        'test "$ZSH_SENTINEL" = yes && ' + verify,
        SSH_CONNECTION="fixture",
    )
    assert b"\r\nSHELL_OK\r\n" in output and b"[ssh]" in output, output
    assert b"feature/percent%F" in output, output
print("PASS PTY startup and SSH context")
