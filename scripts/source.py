#!/usr/bin/env python3
"""apps.json, the source that Eider and other sideloading apps read.

    scripts/source.py record --notes "What changed."   after publishing a release
    scripts/source.py check                            what the workflow runs

Both download the IPA of the latest release and read every value from that file,
so the source cannot promise anything else. Standard library only.
"""

import argparse
import hashlib
import io
import json
import os
import plistlib
import re
import subprocess
import sys
import zipfile
from pathlib import Path

ROOT = Path(__file__).resolve().parent.parent
SOURCE = ROOT / "apps.json"
REPOSITORY = "ayush5harma/fleet-remote"
BUNDLE_ID = "io.github.ayush5harma.FleetRemote"
# 0.2.0 can end the tmux server on the Mac, so nothing older is ever offered.
OLDEST = (0, 3, 0)


def fetch(url: str) -> bytes:
    """With curl: Python from python.org comes without certificates on a Mac."""
    # Only GitHub's API gets the token, which raises its limit on a shared
    # runner. It goes in by stdin, where a list of processes does not show it.
    token = os.environ.get("GITHUB_TOKEN") if url.startswith("https://api.github.com/") else None
    header = f"Authorization: Bearer {token}\n" if token else ""
    command = ["curl", "-sSfL", "--proto", "=https", "--retry", "3", "--max-time", "120", "-H", "@-", url]
    answer = subprocess.run(command, input=header.encode(), stdout=subprocess.PIPE)
    if answer.returncode:
        sys.exit(f"could not load {url}")
    return answer.stdout


def facts(ipa: bytes) -> dict:
    """What the IPA says about itself. One that someone signed is refused: its
    profile names their team and devices."""
    with zipfile.ZipFile(io.BytesIO(ipa)) as archive:
        names = archive.namelist()
        signed = [n for n in names if n.endswith(".mobileprovision") or "/_CodeSignature/" in n]
        if signed:
            sys.exit(f"the IPA is signed or holds a profile: {signed[0]}")
        info = [n for n in names if re.fullmatch(r"Payload/[^/]+\.app/Info\.plist", n)]
        if len(info) != 1:
            sys.exit(f"the IPA holds {len(info)} apps")
        plist = plistlib.loads(archive.read(info[0]))
    if plist["CFBundleIdentifier"] != BUNDLE_ID:
        sys.exit(f"the IPA is {plist['CFBundleIdentifier']}, not {BUNDLE_ID}")
    return {
        "version": plist["CFBundleShortVersionString"],
        "buildVersion": plist["CFBundleVersion"],
        "size": len(ipa),
        "sha256": hashlib.sha256(ipa).hexdigest(),
        "minOSVersion": plist["MinimumOSVersion"],
    }


def latest() -> dict:
    """The entry for the latest release, without its notes."""
    release = json.loads(fetch(f"https://api.github.com/repos/{REPOSITORY}/releases/latest"))
    assets = [a for a in release["assets"] if a["name"].endswith(".ipa")]
    if len(assets) != 1:
        sys.exit(f"{release['tag_name']} has {len(assets)} IPAs")
    url = assets[0]["browser_download_url"]
    entry = facts(fetch(url))
    if release["tag_name"] != "v" + entry["version"]:
        sys.exit(f"{release['tag_name']} holds version {entry['version']}")
    return entry | {"date": release["published_at"], "downloadURL": url}


def number(entry: dict) -> tuple:
    return tuple(int(part) for part in entry["version"].split("."))


def problems(source: dict, newest: dict) -> list:
    if [app["bundleIdentifier"] for app in source["apps"]] != [BUNDLE_ID]:
        return [f"the source must list {BUNDLE_ID} and nothing else"]
    versions = source["apps"][0]["versions"]
    found = []
    order = [number(entry) for entry in versions]
    if order != sorted(set(order), reverse=True):
        found.append("each version must be listed once, the newest first")
    if any(n < OLDEST for n in order):
        found.append(f"nothing older than {'.'.join(map(str, OLDEST))} may be listed")
    listed = versions[0] if versions else {}
    for key, value in newest.items():
        if listed.get(key) != value:
            found.append(f"{key} is {listed.get(key)!r}, the latest release says {value!r}")
    # The pictures are served from main, where a file can be renamed.
    prefix = f"https://raw.githubusercontent.com/{REPOSITORY}/main/"
    app = source["apps"][0]
    for url in [source["iconURL"], app["iconURL"], *app["screenshots"]["iphone"], *app["screenshots"]["ipad"]]:
        if not url.startswith(prefix) or not (ROOT / url.removeprefix(prefix)).is_file():
            found.append(f"no such picture: {url}")
    return found


def main() -> None:
    parser = argparse.ArgumentParser(description=__doc__, formatter_class=argparse.RawDescriptionHelpFormatter)
    parser.add_argument("command", choices=["record", "check"])
    parser.add_argument("--notes", help="what changed, for people who update")
    options = parser.parse_args()
    if options.command == "record" and not options.notes:
        parser.error("record needs --notes")

    source = json.loads(SOURCE.read_text())
    newest = latest()
    if options.command == "record":
        app = source["apps"][0]
        others = [entry for entry in app["versions"] if entry["version"] != newest["version"]]
        app["versions"] = sorted([newest | {"localizedDescription": options.notes}, *others], key=number, reverse=True)
    found = problems(source, newest)
    if found:
        sys.exit("apps.json does not match:\n  " + "\n  ".join(found) + "\nAfter a release, run scripts/source.py record.")
    if options.command == "record":
        SOURCE.write_text(json.dumps(source, indent=2, ensure_ascii=False) + "\n")
    print(f"apps.json offers {newest['version']} ({newest['buildVersion']}), {newest['size']} bytes, {newest['sha256']}")


if __name__ == "__main__":
    main()
