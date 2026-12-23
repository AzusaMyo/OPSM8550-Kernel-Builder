#!/usr/bin/env python3
"""Offline checks for dependency proposals, cache scope and release comparisons."""
from datetime import datetime, timedelta, timezone
import json
import os
from pathlib import Path
import runpy
import shutil
import subprocess
import tempfile

scripts = Path(__file__).resolve().parents[1]
candidates = runpy.run_path(str(scripts / "cache-maintenance.py"))["candidates"]
now = datetime.now(timezone.utc)
ref = "refs/heads/main"


def cache(i, age, branch=ref, version="v1", prefix="Linux-ccache-v2-phone"):
    timestamp = (now - timedelta(days=age)).isoformat()
    return dict(id=i, key=f"{prefix}-2026-W42-sources-{i:064x}", ref=branch, version=version,
                last_accessed_at=timestamp, created_at=timestamp)


entries = [cache(1, 1), cache(2, 2), cache(3, 5), cache(4, 6, "refs/heads/dev"),
           cache(5, 5, version="v2"), cache(6, 6, prefix="Linux-aosp-clang-v4"),
           cache(7, 4, prefix="Linux-ccache-v2-another")]
assert [x["id"] for x in candidates(entries, ref, now)] == [3]
assert not list(candidates(entries, "refs/heads/dev", now))

with tempfile.TemporaryDirectory() as temp:
    root = Path(temp)
    repo = root / "source"

    def git(*args):
        return subprocess.check_output(["git", "-C", repo, *args], text=True).strip()

    repo.mkdir()
    git("init", "-q", "-b", "stable")
    git("config", "user.email", "test@example.invalid")
    git("config", "user.name", "Test")
    header = repo / "kernel_patches/include/linux/susfs.h"
    header.parent.mkdir(parents=True)
    header.write_text('#define SUSFS_VERSION "v2.4.0"\n')
    git("add", ".")
    git("commit", "-qm", "baseline")
    old = git("rev-parse", "HEAD")
    git("commit", "-q", "--allow-empty", "-m", "candidate")
    new = git("rev-parse", "HEAD")
    git("switch", "-qc", "major")
    header.write_text('#define SUSFS_VERSION "v3.0.0"\n')
    git("commit", "-qam", "major change")
    config = {"susfs": {"repo": repo.as_uri(), "v24_commits": {"stable": old, "major": old}},
              "finasu": {"susfs_commits": {"stable": old}}}
    propose = runpy.run_path(str(scripts / "propose-updates.py"))["propose"]
    propose(json.dumps(config, indent=2) + "\n", root)
    patch = (root / "updates.patch").read_text()
    assert f'+      "stable": "{new}"' in patch
    assert not any("major" in line for line in patch.splitlines() if line.startswith("+"))
    assert "manual review" in (root / "review.md").read_text()
    assert patch.count('-      "stable"') == 1

    # Exercise comparison against the last matching variant using a local gh stub.
    base = dict(profile_id="sm8550-test", branch="17.0", root_solution="None", rom_gki_module_compat=False,
                supported_android_versions="17", clang="clang-r584948", modules_commit="a"*40, kernel_commit=old)
    (root / "before.json").write_text(json.dumps(base))
    (root / "build-info-None.json").write_text(json.dumps(dict(base, kernel_commit=new)))
    gh = root / "gh"
    gh.write_text("""#!/bin/sh
set -eu
if [ "$1" = api ]; then
  echo '[{"draft":false,"tag_name":"kernel-build-23","assets":[{"name":"sm8550-test_None.zip"}]}]'
else
  test "$3" = kernel-build-23
  cp before.json "$7/build-info-None.json"
fi
""")
    gh.chmod(0o755)
    env = dict(os.environ, GH_REPO="test/test", GITHUB_RUN_ID="100", PATH=temp + os.pathsep + os.environ["PATH"])
    notes = root / "release-notes.md"
    notes.write_text("existing notes")
    subprocess.run(["python3", scripts / "release-report.py", root], cwd=root, env=env, check=True)
    assert notes.read_text().endswith("existing notes")
    assert f"Kernel `{old[:12]}` → `{new[:12]}`" in notes.read_text()
    assert "kernel-build-23" in notes.read_text()

    # Run the local entry point against fixture Git remotes, without compiling.
    local = repo / "scripts"
    shutil.copytree(scripts, local, ignore=shutil.ignore_patterns("tests"))
    uname = root / "uname"
    uname.write_text('#!/bin/sh\necho "Linux x86_64"\n')
    uname.chmod(0o755)
    (local / "prepare-build-inputs.sh").write_text('mkdir "$SOC"\n')
    (local / "compile-kernel.sh").write_text('test "$KERNEL_COMMIT" = "$EXPECTED_SHA" && test "$BUILD_MODE" = "Patch/config validation only"\n')
    git("branch", "17.0", new)
    env.update(LOCAL_BUILD_ROOT=str(root / "jobs"), INPUT_BUILD_PROFILE="SM8550 | OnePlus 11 / 12R | crDroid",
               INPUT_KERNEL_BRANCH="17.0", GIT_CONFIG_COUNT="2", EXPECTED_SHA=new)
    for i, suffix in enumerate(("", "-modules")):
        env[f"GIT_CONFIG_KEY_{i}"] = f"url.{repo.as_uri()}.insteadOf"
        env[f"GIT_CONFIG_VALUE_{i}"] = f"https://github.com/crdroidandroid/android_kernel_oneplus_sm8550{suffix}.git"
    subprocess.run(["bash", local / "build-local.sh", "--validate"], env=env, check=True)
    workspace, = (root / "jobs").iterdir()
    assert (workspace / "summary.md").is_file()
    assert not (workspace / "release-assets").exists()
print("PASS: bounded cache cleanup, candidate filtering, release deltas and isolated local validation")
