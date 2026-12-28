"""Update the static download page from the latest published GitHub release."""

import argparse
import hashlib
import json
import os
from pathlib import Path
import re
import stat
import tempfile
from urllib.request import Request, urlopen


REPO = "hexyans/Unseen"
GITHUB = f"https://github.com/{REPO}"
LATEST = f"https://api.github.com/repos/{REPO}/releases/latest"
PUBLIC_PAGE = "https://unseen.hexyans.com/download/index.html"
VERSION = r"[0-9]+\.[0-9]+\.[0-9]+"
DOWNLOAD = Path("website/download")


def fetch(url):
    return urlopen(Request(url, headers={
        "User-Agent": f"Unseen-Release-Sync/1.0 (+{GITHUB})",
        "Cache-Control": "no-cache",
    }), timeout=20)


def version_key(version):
    return tuple(map(int, version.split(".")))


def release_info(data):
    tag = data["tag_name"]
    if data["draft"] or data["prerelease"] or not re.fullmatch("v" + VERSION, tag):
        raise ValueError("Expected a published stable release")
    version = tag[1:]
    filename = f"Unseen-{version}.dmg"
    url = f"{GITHUB}/releases/download/{tag}/{filename}"
    asset, = [a for a in data["assets"] if a["name"] == filename]
    digest = asset.get("digest") or ""
    if (asset["state"] != "uploaded" or asset["size"] <= 0
            or asset["browser_download_url"] != url
            or not re.fullmatch("sha256:[0-9a-f]{64}", digest)):
        raise ValueError(f"{filename} is not ready")
    return version, url, digest[7:]


def render(page, version, digest):
    # Change only the release fields. Keep the site design and video independent.
    current, = re.findall(rf"版本 ({VERSION}) ", page)
    if version_key(version) < version_key(current):
        raise ValueError("Refusing to roll back the download page")
    fields = [
        "版本 {} ",
        GITHUB + '/releases/tag/v{}"',
        GITHUB + '/releases/download/v{0}/Unseen-{0}.dmg"',
        GITHUB + '/archive/refs/tags/v{}.zip"',
        "<p>Unseen-{}.dmg</p>",
    ]
    for field in fields:
        old = field.format(current)
        if page.count(old) != 1:
            raise ValueError(f"Missing or ambiguous release field: {old}")
        page = page.replace(old, field.format(version))
    page, count = re.subn(r"<code>[0-9a-f]{64}</code>", f"<code>{digest}</code>", page)
    if count != 1:
        raise ValueError("Expected one checksum")
    return page


def replace_page(path, content):
    with tempfile.NamedTemporaryFile(dir=path.parent, delete=False) as file:
        temp = Path(file.name)
        try:
            file.write(content)
            file.flush()
            os.fsync(file.fileno())
            temp.chmod(0o644)
            os.replace(temp, path)
        finally:
            temp.unlink(missing_ok=True)


def old_packages(directory, version):
    for path in directory.iterdir():
        match = re.fullmatch(rf"Unseen-({VERSION})\.dmg", path.name)
        if (match and version_key(match[1]) < version_key(version)
                and stat.S_ISREG(path.lstat().st_mode)):
            yield path


def sync(prune=False):
    if DOWNLOAD.is_symlink() or DOWNLOAD.parent.is_symlink():
        raise ValueError("Refusing a symlinked website or download directory")
    index = DOWNLOAD / "index.html"
    if not stat.S_ISREG(index.lstat().st_mode):
        raise ValueError("Expected a regular download page")
    with fetch(LATEST) as response:
        version, url, digest = release_info(json.load(response))
    original = index.read_bytes()
    updated = render(original.decode(), version, digest).encode()
    obsolete = list(old_packages(DOWNLOAD, version)) if prune else []
    if updated == original and not obsolete:
        return

    # Stream only when switching versions or retiring a mirror. Never store a DMG.
    with fetch(url) as response:
        if hashlib.file_digest(response, "sha256").hexdigest() != digest:
            raise ValueError("The published DMG does not match GitHub's checksum")
    if index.read_bytes() != original:
        raise RuntimeError("Download page changed during sync, retry later")
    if updated != original:
        replace_page(index, updated)
        print(f"Published Unseen {version} on the download page")

    if obsolete:
        with fetch(PUBLIC_PAGE) as response:
            if response.read() != updated:
                raise RuntimeError("Public page not yet current, retaining older mirrors")
        for path in obsolete:
            if index.read_bytes() == updated and stat.S_ISREG(path.lstat().st_mode):
                path.unlink()
                print(f"Removed {path.name}")


if __name__ == "__main__":
    parser = argparse.ArgumentParser(description=__doc__)
    parser.add_argument("--prune", action="store_true", help="Retire older Unseen DMGs in website/download only")
    sync(parser.parse_args().prune)
