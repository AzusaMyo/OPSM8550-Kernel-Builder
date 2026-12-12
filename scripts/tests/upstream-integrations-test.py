#!/usr/bin/env python3
"""Check that grouped smoke tests share shallow objects and isolate source edits."""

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

print("PASS: shared shallow sources, independent integration checkouts, and continued validation after a failure")
