#!/usr/bin/env python3
"""Report superseded weekly ccache snapshots and optionally reclaim space."""
import argparse
from datetime import datetime, timedelta, timezone
import json
import os
import re
import subprocess

KEY = re.compile(r"(Linux-ccache-v2-.+)-[0-9]{4}-W[0-9]{2}-sources-[0-9a-f]{64}")


def candidates(caches, ref, now):
    seen = set()
    for entry in sorted(caches, key=lambda c: c["created_at"], reverse=True):
        match = KEY.fullmatch(entry["key"])
        if not match or entry["ref"] != ref:
            continue
        group = (match[1], entry["version"])
        last = datetime.fromisoformat(entry["last_accessed_at"].replace("Z", "+00:00"))
        if group in seen and last < now - timedelta(days=3):
            yield entry
        seen.add(group)


def main():
    parser = argparse.ArgumentParser(description=__doc__)
    parser.add_argument("--prune", action="store_true")
    args = parser.parse_args()
    ref = os.environ["GITHUB_REF"]
    endpoint = f"repos/{os.environ['GITHUB_REPOSITORY']}/actions/caches"
    pages = json.loads(subprocess.check_output(
        ["gh", "api", "--paginate", "--slurp", endpoint + "?per_page=100"], timeout=60))
    caches = [c for page in pages for c in page["actions_caches"]]
    stale = list(candidates(caches, ref, datetime.now(timezone.utc)))
    total = sum(c["size_in_bytes"] for c in caches)
    size = sum(c["size_in_bytes"] for c in stale)
    print("### Build cache usage\n")
    print(f"Repository usage is {total / 2**30:.2f} GiB. "
          f"{len(stale)} older snapshots qualify for cleanup ({size / 2**30:.2f} GiB).")
    if not args.prune:
        print("Preview only. No cache entries deleted.")
    for cache in stale:
        cache_id = int(cache["id"])
        if args.prune:
            subprocess.run(["gh", "api", "--method", "DELETE", f"{endpoint}/{cache_id}"],
                           timeout=30, check=True)
        print(f"- Cache {cache_id} ({cache['size_in_bytes'] / 2**20:.0f} MiB)")


if __name__ == "__main__":
    main()
