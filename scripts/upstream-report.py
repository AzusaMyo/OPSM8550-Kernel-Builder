#!/usr/bin/env python3
"""Compare resolved refs with a previous successful health run."""
import json
from pathlib import Path
import sys

directory, previous, output = map(Path, sys.argv[1:])
old = json.loads(previous.read_text()) if previous.exists() else {}
current = {}
for path in sorted(directory.glob("output-*")):
    values = dict(line.split("=", 1) for line in path.read_text().splitlines())
    current[values["profile_id"]] = {
        key: values[key] for key in ("kernel_branch", "modules_branch", "kernel_commit", "modules_commit",
                                    "ksu_commit", "susfs_commit", "nomount_commit", "anykernel_commit",
                                    "clang_version")
    }
if not current:
    sys.exit("Empty upstream snapshot")
print("\n### Changes since the previous successful resolution\n")
if not old:
    print("No previous snapshot available. Recording a baseline.")
elif old == current:
    print("No changes detected.")
else:
    for profile in sorted(old.keys() | current.keys()):
        if profile not in old or profile not in current:
            print(f"- {profile} {'added' if profile in current else 'removed'}")
            continue
        for key, value in current[profile].items():
            before = old[profile].get(key)
            if before != value:
                print(f"- {profile} {key} `{before}` → `{value}`")
output.write_text(json.dumps(current, sort_keys=True, indent=2) + "\n")
