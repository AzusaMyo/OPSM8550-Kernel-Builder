#!/usr/bin/env python3
"""Prepare a reviewable patch for shared SUSFS snapshots, without touching the checkout."""
import argparse
import difflib
import json
from pathlib import Path
import re
import subprocess
import tempfile

PINS = Path(__file__).parent / "config/pins.json"


def git(directory, *args):
    return subprocess.check_output(["git", "-C", directory, *args], text=True, timeout=75).strip()


def propose(source, folder):
    config = json.loads(source)
    if json.dumps(config, indent=2) + "\n" != source:
        raise ValueError("unexpected pin file format")
    repo = config["susfs"]["repo"]
    pins = config["susfs"]["v24_commits"]
    notes = ["## Shared SUSFS snapshot review", ""]
    with tempfile.TemporaryDirectory() as checkout:
        git(checkout, "init", "-q")
        for branch, old in pins.items():
            try:
                git(checkout, "fetch", "-q", "--depth=64", "--no-tags", repo, "refs/heads/" + branch)
                new = git(checkout, "rev-parse", "FETCH_HEAD")
                if old == new:
                    notes.append(f"- {branch} is current.")
                    continue
                if not re.fullmatch("[0-9a-f]{40}", new):
                    raise ValueError("unexpected SHA")
                git(checkout, "merge-base", "--is-ancestor", old, new)
                header = git(checkout, "show", new + ":kernel_patches/include/linux/susfs.h")
                if not re.search(r'^#define\s+SUSFS_VERSION\s+"v2\.4\.0"$', header, re.M):
                    raise ValueError("version drift")
                diff = git(checkout, "diff", "--shortstat", old, new, "--", "kernel_patches")
                notes.append(f"- {branch} `{old[:12]}` → `{new[:12]}` ({diff or 'no patch changes'})")
                pins[branch] = new
            except (subprocess.SubprocessError, ValueError):
                notes.append(f"- {branch} needs manual review. Check connectivity, ancestry and version.")
    notes.extend(["", "Only shared v2.4.0 pins are eligible. Keep paired and legacy snapshots separate.",
                  "Run the upstream health matrix and review the results before merging."])
    updated = json.dumps(config, indent=2) + "\n"
    patch = "".join(difflib.unified_diff(source.splitlines(True), updated.splitlines(True),
                                         "a/scripts/config/pins.json", "b/scripts/config/pins.json"))
    folder.mkdir(parents=True, exist_ok=True)
    (folder / "updates.patch").write_text(patch)
    (folder / "review.md").write_text("\n".join(notes) + "\n")


if __name__ == "__main__":
    parser = argparse.ArgumentParser(description=__doc__)
    parser.add_argument("folder", type=Path)
    args = parser.parse_args()
    propose(PINS.read_text(), args.folder)
