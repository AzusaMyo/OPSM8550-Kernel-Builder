#!/usr/bin/env python3
"""Check that grouped smoke tests share shallow objects and isolate source edits."""

import json
import os
from pathlib import Path
import shutil
import subprocess
import tempfile

scripts = Path(__file__).resolve().parents[1]
profiles = [
    ("SM8550 | OnePlus 11 / 12R | LineageOS (recommended)", "lineage-23.2", "LineageOS",
     "android_kernel_oneplus_sm8550-modules.git"),
    ("SM8550 | OnePlus 11 | OnePlus official", "oneplus/sm8550_b_16.0.0_oneplus_11", "OnePlusOSS",
     "android_kernel_modules_and_devicetree_oneplus_sm8550.git"),
]


def git(*args):
    subprocess.run(["git", *args], check=True, stdout=subprocess.DEVNULL)


with tempfile.TemporaryDirectory() as temporary:
    fixture = Path(temporary).resolve()
    test_scripts = fixture / "scripts"
    shutil.copytree(scripts, test_scripts, ignore=shutil.ignore_patterns("tests"))
    (test_scripts / "compile-kernel.sh").write_text("""set -euo pipefail
test "$(git -C "$SOC" rev-parse HEAD)" = "$KERNEL_COMMIT"
test "$(git -C "$MODULES_CLONE_DIR" rev-parse HEAD)" = "$MODULES_COMMIT"
test "$(cat "$SOC/tracked")" = pristine-kernel
test "$(cat "$MODULES_CLONE_DIR/tracked")" = pristine-modules
test ! -e "$LOCAL_SOURCE_ROOT/$SOC/tracked"
test ! -e "$LOCAL_SOURCE_ROOT/$MODULES_CLONE_DIR/tracked"
for tree in "$SOC" "$MODULES_CLONE_DIR"; do
  git_dir="$(git -C "$tree" rev-parse --absolute-git-dir)"
  test -s "$git_dir/objects/info/alternates"
  test -s "$git_dir/shallow"
done
if [[ "$SOURCE_LAYOUT" == oneplus-official ]]; then
  test "$(readlink "$SOC")" = "$PWD/$MODULES_CLONE_DIR/kernel_platform/msm-kernel"
fi
echo modified > "$SOC/tracked"
echo modified > "$MODULES_CLONE_DIR/tracked"
echo smoke >> "$SMOKE_TRACE"
if [[ "$MOCK_FAIL_FIRST" == 1 && "$(wc -l < "$SMOKE_TRACE")" -eq 1 ]]; then
  exit 1
fi
""")
    for index, (profile, branch, owner, modules_name) in enumerate(profiles):
        work = fixture / f"profile-{index}"
        work.mkdir()
        repositories = {}
        for label in ("kernel", "modules"):
            repo = work / label
            git("init", "-q", "-b", branch, str(repo))
            git("-C", str(repo), "-c", "user.name=Test", "-c", "user.email=test@example.invalid",
                "commit", "--allow-empty", "-qm", "parent")
            (repo / "tracked").write_text(f"pristine-{label}\n")
            git("-C", str(repo), "add", ".")
            git("-C", str(repo), "-c", "user.name=Test", "-c", "user.email=test@example.invalid",
                "commit", "-qm", label)
            repositories[label] = repo.as_uri()
        trace = work / "trace"
        env = dict(os.environ, INPUT_BUILD_PROFILE=profile,
                   INPUT_ROOT_SOLUTIONS="No root changes\nNo root changes\n",
                   GITHUB_STEP_SUMMARY=str(work / "summary"), RUNNER_TEMP=str(work),
                   SMOKE_TRACE=str(trace), MOCK_FAIL_FIRST=str(index), GIT_CONFIG_COUNT="2",
                   GIT_CONFIG_KEY_0=f"url.{repositories['kernel']}.insteadOf",
                   GIT_CONFIG_VALUE_0=f"https://github.com/{owner}/android_kernel_oneplus_sm8550.git",
                   GIT_CONFIG_KEY_1=f"url.{repositories['modules']}.insteadOf",
                   GIT_CONFIG_VALUE_1=f"https://github.com/{owner}/{modules_name}")
        result = subprocess.run(["bash", str(test_scripts / "check-upstream-integrations.sh")],
                                env=env, text=True, capture_output=True)
        assert result.returncode == index, result.stdout + result.stderr
        assert trace.read_text().splitlines() == ["smoke", "smoke"], result.stdout + result.stderr
        assert result.stderr.count(" -> FETCH_HEAD") == 2, result.stdout + result.stderr
        assert not list(work.glob("upstream-integrations.*"))

        # Exercise the artifact path with real shallow packs and no shared worktree.
        lock = dict(SOC="sm8550", SOURCE_LAYOUT="oneplus-official" if index else "community-flat",
                    KERNEL_CLONE_DIR="sm8550-kernel" if index else "sm8550", MODULES_CLONE_DIR="sm8550-modules",
                    KERNEL_BRANCH=branch, MODULES_BRANCH=branch)
        for label, url in repositories.items():
            lock[label.upper() + "_REPO"] = url
            lock[label.upper() + "_COMMIT"] = subprocess.check_output(
                ["git", "-C", str(work / label), "rev-parse", "HEAD"], text=True).strip()
        env.update(lock, BUILD_MODE="Patch/config validation only", SOURCE_LOCK=json.dumps(lock),
                   GITHUB_WORKSPACE=str(work))
        subprocess.run(["bash", str(test_scripts / "pack-sources.sh")], cwd=work, env=env,
                       check=True, capture_output=True)
        packs = work / "source-packs"
        for mode in ("shared", "corrupt"):
            consumer = work / mode
            consumer.mkdir()
            if mode == "corrupt":
                (packs / (lock["KERNEL_COMMIT"] + ".pack")).write_bytes(b"truncated")
            env.update(SOURCE_PACK_DIR=str(packs), GITHUB_WORKSPACE=str(consumer))
            result = subprocess.run(["bash", str(test_scripts / "prepare-build-inputs.sh")],
                                    cwd=consumer, env=env, text=True, capture_output=True)
            assert not result.returncode, result.stdout + result.stderr
            assert result.stdout.count("Reused shared") == (2 if mode == "shared" else 1)
            for tree, label in (("sm8550", "kernel"), ("sm8550-modules", "modules")):
                assert (consumer / tree / "tracked").read_text().strip() == f"pristine-{label}"
                assert subprocess.check_output(["git", "-C", str(consumer / tree), "rev-list", "--count", "HEAD"]) == b"1\n"

print("PASS: shared shallow sources, independent integration checkouts, and continued validation after a failure")
