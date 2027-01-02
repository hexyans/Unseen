#!/usr/bin/env python3
"""Run only detached AppKit fixtures, never the interactive overlay suite."""
import argparse
import filecmp
import os
from pathlib import Path
import re
import shutil
import subprocess
import sys
import tempfile

ROOT = Path(__file__).resolve().parents[1]
GROUPS = (
    "window-placement-offscreen", "window-resize-offscreen", "window-crop-offscreen",
    "settings-architecture-offscreen", "settings-navigation-offscreen",
    "capture-offscreen", "appearance-offscreen", "recording-offscreen", "album-offscreen",
)


def compare_outputs(baseline, actual):
    """Compare deterministic renders and preferences, excluding logs and generated media."""
    def artifacts(folder):
        return {p.name for p in folder.iterdir() if p.is_file() and p.suffix in {".png", ".plist"}}

    expected, produced = artifacts(baseline), artifacts(actual)
    differences = []
    for name in sorted(expected | produced):
        if name not in expected:
            differences.append(f"new: {name}")
        elif name not in produced:
            differences.append(f"missing: {name}")
        elif not filecmp.cmp(baseline / name, actual / name, shallow=False):
            differences.append(f"changed: {name}")
    return len(expected & produced), differences


def make_fixtures(folder):
    """Use generated colours and tones only. Never open capture devices."""
    folder.mkdir()

    def encode(*args):
        subprocess.run(["ffmpeg", "-nostdin", "-v", "error", *args], cwd=folder, check=True)

    encode("-f", "lavfi", "-i", "color=c=blue:s=320x240:r=10:d=22",
           "-f", "lavfi", "-i", "sine=frequency=440:sample_rate=48000:duration=22",
           "-f", "lavfi", "-i", "sine=frequency=660:sample_rate=48000:duration=22",
           "-map", "0:v", "-map", "1:a", "-map", "2:a",
           "-c:v", "libx264", "-preset", "ultrafast", "-g", "20", "-c:a", "aac",
           "-ac:a:0", "2", "-filter:a:0", "volume=2", "-ac:a:1", "1", "dual.mp4")
    encode("-i", "dual.mp4", "-map", "0", "-c", "copy", "dual.mov")
    # Omit the final fragment index to model a writer interrupted before closing.
    def fragment(stream, output):
        encode("-i", "dual.mp4", "-map", stream, "-c", "copy",
               "-movflags", "+frag_keyframe+empty_moov+skip_trailer", "-frag_duration", "2000000", output)

    for ext in ("mp4", "mov"):
        fragment("0:v", f"separate.{ext}")
        fragment("0:a:0", f"separate.{ext}-system.mp4")
        fragment("0:a:1", f"separate.{ext}-microphone.mp4")
    for suffix in ("", "-system.mp4"):
        shutil.copyfile(folder / ("separate.mp4" + suffix), folder / ("separate-missing.mp4" + suffix))
    shutil.copyfile(folder / "separate.mov", folder / "crashed.mov")


def main():
    parser = argparse.ArgumentParser(description=__doc__)
    parser.add_argument("groups", nargs="*", help="default: " + ", ".join(GROUPS))
    parser.add_argument("--media", action="store_true", help="also test audio, recovery and video import (ffmpeg)")
    parser.add_argument("--release", action="store_true", help="test the optimized executable")
    parser.add_argument("--compare-to", type=Path, metavar="RUN",
                        help="fail if PNG or plist files differ from a previous offscreen output directory")
    args = parser.parse_args()
    if args.media and not shutil.which("ffmpeg"):
        parser.error("--media requires ffmpeg")
    groups = list(dict.fromkeys(args.groups or GROUPS))
    for name in groups:
        if name not in GROUPS and name != "hotkey-recorder-offscreen":
            parser.error(f"unsupported offscreen group: {name}")
        if args.compare_to and not (args.compare_to / name).is_dir():
            parser.error(f"missing baseline group: {args.compare_to / name}")

    build_root = ROOT / ".build"
    build_root.mkdir(exist_ok=True)
    build = [
        "swift", "build", "-c", "release" if args.release else "debug",
        "--build-path", str(build_root / "selftest"),
        "-Xswiftc", "-DUNSEEN_SELFTEST",
    ]
    subprocess.run(build, cwd=ROOT, check=True)
    binary = Path(subprocess.check_output(build + ["--show-bin-path"], cwd=ROOT, text=True).strip()) / "Unseen"
    out = Path(tempfile.mkdtemp(prefix="offscreen-", dir=build_root))
    print(f"Logs and renders: {out}", flush=True)
    env = {k: v for k, v in os.environ.items() if not k.startswith("UNSEEN_")}
    env.update(UNSEEN_OVERLAY_TEST="1", UNSEEN_REQUIRE_OFFSCREEN="1",
               UNSEEN_TEST_APP_INFO=str(ROOT / "Resources/Info.plist"))
    if args.media:
        fixtures = out / "fixtures"
        make_fixtures(fixtures)
        env.update(UNSEEN_TEST_RECORDING_FIXTURES=str(fixtures), UNSEEN_TEST_RECOVERY_FIXTURES=str(fixtures))

    failed = []
    total = 0
    compared = 0
    for name in groups:
        directory = out / name
        home = directory / "home"
        home.mkdir(parents=True)
        env.update(UNSEEN_HOME=str(home), UNSEEN_OVERLAY_TEST_FOCUS=name, UNSEEN_TEST_OUT=str(directory))
        log = directory / "test.log"
        try:
            with log.open("wb") as stream:
                result = subprocess.run([binary], cwd=ROOT, env=env, stdout=stream, stderr=stream, timeout=180)
        except subprocess.TimeoutExpired:
            print(f"{name} timed out (see {log})", file=sys.stderr)
            failed.append(name)
            continue
        output = log.read_text(errors="replace")
        summary = re.search(r"\[overlay-test\] checks=([1-9]\d*) failures=0$", output, re.MULTILINE)
        if result.returncode or not summary or "[overlay-test] RESULT: PASS" not in output:
            failed.append(name)
            print(f"{name} failed (see {log})", file=sys.stderr)
            for line in output.splitlines():
                if "FAIL" in line:
                    print(line, file=sys.stderr)
            continue
        if args.compare_to:
            count, differences = compare_outputs(args.compare_to / name, directory)
            compared += count
            if differences:
                failed.append(name)
                for difference in differences:
                    print(f"{name} {difference}", file=sys.stderr)
                continue
        total += int(summary[1])
        print(f"{name} passed ({summary[1]})", flush=True)
    if args.compare_to:
        print(f"Compared {compared} PNG and plist files")
    print(f"{total} checks in passing groups, {len(failed)} failed groups")
    return int(bool(failed))


if __name__ == "__main__":
    sys.exit(main())
