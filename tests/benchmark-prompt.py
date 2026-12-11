#!/usr/bin/env python3
"""Compare the approved baseline and current prompt on disposable Git fixtures."""
import argparse
import hashlib
import math
import os
from pathlib import Path
import statistics
import subprocess
import tempfile
import time

BASELINE = "bcd2d5d727f7327133c419742b5cec4f2a515934"
REPO = Path(__file__).resolve().parents[1]
SCENARIOS = ("clean", "dirty", "untracked-heavy")


def git(cwd, env, *args):
    return subprocess.check_output(["git", *args], cwd=cwd, env=env)


def fixture(path, env, scenario, untracked_count):
    path.mkdir()
    git(path, env, "init", "-q")
    git(path, env, "symbolic-ref", "HEAD", "refs/heads/feature/benchmark")
    for number in range(100):
        (path / f"tracked-{number:03}").write_text("baseline\n")
    git(path, env, "add", ".")
    git(path, env, "-c", "user.name=Fixture", "-c",
        "user.email=fixture@example.invalid", "commit", "-qm", "fixture")
    # Stale stat data exposes an index refresh even for unchanged file contents.
    stamp = path / "tracked-000"
    changed = stamp.stat().st_mtime_ns + 2_000_000_000
    os.utime(stamp, ns=(changed, changed))
    if scenario == "dirty":
        (path / "tracked-001").write_text("unstaged\n")
        (path / "tracked-002").write_text("staged\n")
        git(path, env, "add", "tracked-002")
    elif scenario == "untracked-heavy":
        for number in range(untracked_count):
            directory = path / f"untracked-{number // 50:04}"
            directory.mkdir(exist_ok=True)
            (directory / f"file-{number:06}").touch()


def index_state(path):
    index = path / ".git/index"
    info = index.stat()
    return hashlib.sha256(index.read_bytes()).digest(), info.st_mtime_ns, info.st_ctime_ns


def measure(path, implementation, env, samples, warmup):
    initial = index_state(path)
    command = '''
. "$1"
while IFS= read -r request; do
    __prompt_git W B C Y O R >/dev/null
    printf 'ok\\n'
done
'''
    with subprocess.Popen(
        ["/bin/bash", "--noprofile", "--norc", "-c", command, "benchmark", str(implementation)],
        cwd=path, env=env, stdin=subprocess.PIPE, stdout=subprocess.PIPE,
    ) as shell:
        times = []
        for iteration in range(warmup + samples):
            start = time.perf_counter_ns()
            shell.stdin.write(b"run\n")
            shell.stdin.flush()
            if shell.stdout.readline() != b"ok\n":
                raise RuntimeError(f"prompt runner failed for {implementation}")
            elapsed = (time.perf_counter_ns() - start) / 1_000_000
            if iteration >= warmup:
                times.append(elapsed)
        shell.stdin.close()
        if shell.wait():
            raise RuntimeError(f"prompt shell failed for {implementation}")
    p95 = sorted(times)[math.ceil(len(times) * 0.95) - 1]
    return statistics.median(times), p95, initial == index_state(path)


def main():
    parser = argparse.ArgumentParser(description=__doc__)
    parser.add_argument("--directory", type=Path, help="parent for temporary fixtures, e.g. a microSD mount")
    parser.add_argument("--samples", type=int, default=100)
    parser.add_argument("--warmup", type=int, default=10)
    parser.add_argument("--untracked", type=int, default=5000)
    args = parser.parse_args()
    if args.samples < 1 or args.warmup < 0 or args.untracked < 1:
        parser.error("samples and untracked must be positive, and warmup must be nonnegative")

    with tempfile.TemporaryDirectory(prefix="dotfiles-bench-", dir=args.directory) as temporary:
        root = Path(temporary).resolve()
        env = {
            "PATH": os.environ.get("PATH", os.defpath),
            "HOME": str(root),
            "TMPDIR": str(root),
            "XDG_CONFIG_HOME": str(root / "config"),
            "GIT_CONFIG_NOSYSTEM": "1",
            "LC_ALL": "C",
        }
        legacy = root / "legacy-git"
        legacy.write_bytes(git(REPO, env, "show", f"{BASELINE}:modules/git"))
        index_ok = True
        print(f"Fixture filesystem: {root.parent} | samples={args.samples} | warmup={args.warmup}")
        for scenario in SCENARIOS:
            results = {}
            for name, implementation in (("legacy", legacy), ("new", REPO / "modules/git")):
                path = root / f"{scenario}-{name}"
                fixture(path, env, scenario, args.untracked)
                results[name] = measure(path, implementation, env, args.samples, args.warmup)
                p50, p95, unchanged = results[name]
                print(f"{scenario:16} {name:6} p50={p50:7.3f} ms  p95={p95:7.3f} ms  "
                      f"index={'unchanged' if unchanged else 'changed'}")
            old50, old95, _ = results["legacy"]
            new50, new95, unchanged = results["new"]
            index_ok &= unchanged
            improvement = 100 * (1 - new95 / old95)
            print(f"{'':16} p50 target={'met' if new50 <= old50 else 'missed'}, "
                  f"p95 reduction={improvement:.1f}%")
        if not index_ok:
            parser.exit(1, "The new prompt changed index bytes or timestamps.\n")


if __name__ == "__main__":
    main()
