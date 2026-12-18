"""Reproduce runner-specific pixel failures on the PR base before reporting a warning."""
from pathlib import Path
import re
import subprocess
import sys
import tempfile

# Delete these exceptions once the rendering fixtures are independent of the host display.
PIXEL_CHECKS = {
    "capture-offscreen": "toolbar glyphs: the freestanding counter has two clear strokes on each axis at 1× (selected=true)",
    "appearance-offscreen": "capsule: the read-out and the buttons reach the same ink",
}


def require(condition, message):
    if not condition:
        raise SystemExit(message)


def failure(group, log):
    lines = log.splitlines()
    checks = [line for line in lines if line.startswith("[check] ")]
    failed = [line for line in checks if ": FAIL" in line]
    require(group in PIXEL_CHECKS and len(failed) == 1 and
            failed[0].startswith(f"[check] {PIXEL_CHECKS[group]}: FAIL (") and
            lines[-2:] == [f"[overlay-test] checks={len(checks)} failures=1", "[overlay-test] RESULT: FAIL"],
            f"{group} 有其他失败或日志不完整。")
    return len(checks), failed[0]


def run(root, groups):
    result = subprocess.run([sys.executable, "Scripts/test-offscreen.py", *groups], cwd=root,
                            stdout=subprocess.PIPE, stderr=subprocess.STDOUT, text=True)
    output = result.stdout
    print(output, flush=True)
    if result.returncode == 0:
        return {}
    summary = re.search(r"^\d+ checks in passing groups, (\d+) failed groups$", output, re.M)
    folder = re.search(r"^Logs and renders: (.+)$", output, re.M)
    failures = re.findall(r"^([a-z-]+) failed \(see .+\)$", output, re.M)
    require(result.returncode == 1 and summary and folder and failures and
            len(set(failures)) == len(failures) == int(summary[1]) and set(failures) <= PIXEL_CHECKS.keys(),
            "离屏检查未正常完成，或有其他组失败。")
    return {name: failure(name, (Path(folder[1]) / name / "test.log").read_text()) for name in failures}


def main(base):
    current = run(Path.cwd(), [])
    if not current:
        return
    require(re.fullmatch("[0-9a-f]{40}", base) and
            subprocess.check_output(["git", "rev-parse", "HEAD^1"], text=True).strip() == base,
            "无法确认本次合并检查的基线。")
    print(f"在相同环境下复测基线 {base}", flush=True)
    with tempfile.TemporaryDirectory() as temp:
        baseline = Path(temp) / "base"
        subprocess.run(["git", "worktree", "add", "--detach", baseline, base], check=True)
        try:
            previous = run(baseline, sorted(current))
        finally:
            subprocess.run(["git", "worktree", "remove", baseline], check=True)
    require(previous == current, "本次离屏失败与基线不同。")
    for name, (_, line) in current.items():
        print(f"::warning::{name} 在基线 {base} 上有完全相同的像素断言失败。{line}")


if __name__ == "__main__":
    main(sys.argv[1])
