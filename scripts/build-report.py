#!/usr/bin/env python3
"""Record each variant and compare with its last successful build."""
import json
import os
from pathlib import Path
import re
import sys


def record():
    env = os.environ
    base = Path(env["SOC"])
    samples = [tuple(map(int, match)) for match in re.findall(
        r"^sample (\d+) (\d+) (\d+)$", (base / "build-resources.log").read_text(), re.M)]
    counters = {}
    for line in sys.stdin:
        fields = line.split()
        if len(fields) == 2 and fields[1].isdigit():
            counters[fields[0]] = int(fields[1])
    hits = sum(counters.get(key, 0) for key in ("direct_cache_hit", "preprocessed_cache_hit"))
    total = hits + counters.get("cache_miss", 0)
    row = dict(key=env["CCACHE_KEY_PREFIX"], root=env["KSU_TYPE"], branch=env["KERNEL_BRANCH"],
               profile=env["PROFILE_ID"], clang=env["CLANG_VERSION"],
               kernel=env["KERNEL_COMMIT"], modules=env["MODULES_COMMIT"],
               run=int(env["GITHUB_RUN_ID"]), attempt=int(env["GITHUB_RUN_ATTEMPT"]),
               hit=round(hits * 100 / total, 1) if total else None,
               cache_mib=round(counters.get("cache_size_kibibyte", 0) / 1024),
               ram=max((s[0] for s in samples), default=None), swap=max((s[1] for s in samples), default=None))
    for phase in ("checkout", "compiler", "config", "compile", "link", "package"):
        seconds = env.get(phase.upper() + "_SECONDS", "")
        row[phase] = int(seconds) if seconds.isdigit() else None
    Path("metrics.json").write_text(json.dumps(row) + "\n")


def delta(row, previous, field, unit):
    value = row[field]
    if value is None:
        return "—"
    prior = previous.get(field)
    if prior is None:
        return f"{value}{unit}"
    change = value - prior
    return f"{value}{unit} ({change:+.1f} pp)" if field == "hit" else f"{value}{unit} ({change:+d}s)"


def summarize(incoming, baseline):
    history = {}
    if baseline.is_file():
        history = {item["key"]: item for item in json.loads(baseline.read_text())}
    newest = {}
    for path in incoming.rglob("metrics.json"):
        item = json.loads(path.read_text())
        key = item["key"]
        if key not in newest or item["attempt"] > newest[key]["attempt"]:
            newest[key] = item
    if not newest:
        sys.exit("No measurements to summarize")
    print("### Kernel build performance\n")
    print("Changes compare the same profile, branch, compiler, root and GKI mode. "
          "The link phase is included in compile time. RAM and swap are sampled in MiB.\n")
    print("| Branch | Root | Checkout | Clang prep | Config | Compile | Final link phase | Package | "
          "ccache hits | Cache MiB | RAM / swap | Previous run |")
    print("|---|---|---:|---:|---:|---:|---:|---:|---:|---:|---:|---|")
    for key, row in sorted(newest.items()):
        previous = history.get(key, {})
        times = [delta(row, previous, f, "s") for f in ("checkout", "compiler", "config", "compile", "link", "package")]
        previous_run = previous.get("run", "—")
        if previous and any(row[k] != previous[k] for k in ("kernel", "modules")):
            previous_run = f"{previous_run} (sources changed)"
        cells = [row["branch"], row["root"], *times, delta(row, previous, "hit", "%"),
                 row["cache_mib"], f"{row['ram']} / {row['swap']}", previous_run]
        print("| " + " | ".join(str(x).replace("|", "\\|") for x in cells) + " |")
        history[key] = row
    recent = sorted(history.values(), key=lambda item: item["run"], reverse=True)[:200]
    Path("history.json").write_text(json.dumps(recent, indent=2) + "\n")


if __name__ == "__main__":
    if sys.argv[1] == "record":
        record()
    else:
        summarize(Path(sys.argv[1]), Path(sys.argv[2]))
