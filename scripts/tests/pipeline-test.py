#!/usr/bin/env python3
"""Exercise storage, release retries and upstream reporting without privileged calls."""
import hashlib
import json
import os
from pathlib import Path
import subprocess
import tempfile
import zipfile

scripts = Path(__file__).resolve().parents[1]
with tempfile.TemporaryDirectory() as temp:
    root = Path(temp)
    log = root / "commands"
    env = dict(os.environ, PATH=temp + os.pathsep + os.environ["PATH"], RUNNER_TEMP=temp,
               RUNNER_ENVIRONMENT="test", TRACE=str(log), GH_REPO="test/test", GITHUB_RUN_ID="123",
               GITHUB_SHA="a"*40, RELEASE_NAME="test")

    def mock(name, body):
        path = root / name
        path.write_text("#!/bin/sh\nset -eu\n" + body + "\n")
        path.chmod(0o755)

    def run(script, arg, ok=True, **changes):
        log.write_text("")
        proc = subprocess.run(["bash", str(scripts / script), str(arg)], cwd=root,
                              env={**env, **changes}, text=True, capture_output=True)
        assert (proc.returncode == 0) == ok, (proc, log.read_text())
        return log.read_text()

    mock("sudo", 'echo "$*" >> "$TRACE"')
    mock("df", 'echo avail; echo "$((DISK * 1073741824))"')
    mock("free", 'echo "Mem: $((RAM * 1073741824))"; echo "Swap: $((SWAP * 1073741824))"')
    mock("swapon", 'echo "${ACTIVE:-}"')
    config = root / "config"

    def storage(ram, swap, disk, full=False, ok=True, active=""):
        config.write_text("CONFIG_LTO_CLANG_FULL=y\n" if full else "")
        return run("prepare-build-storage.sh", config, ok, RAM=str(ram), SWAP=str(swap),
                   DISK=str(disk), ACTIVE=active)

    assert "fallocate -l 32G" in storage(8, 0, 50, True)
    assert "fallocate -l 16G" in storage(16, 0, 28, True)
    assert "fallocate -l 6G" in storage(16, 2, 50)
    assert "fallocate" not in storage(32, 0, 12)
    assert "fallocate" not in storage(8, 8, 15, True, active=temp + "/kernel-build-swapfile")
    assert not storage(8, 0, 19, ok=False)
    assert not storage(32, 0, 11, ok=False)

    for asset in ("release-notes.md", "kernel.zip", "Image-test", "build-info-test.json", "SHA256SUMS-test"):
        (root / asset).write_text("data")
    mock("sleep", ":")
    mock("gh", r'''
echo "$*" >> "$TRACE"
case "$1 $2" in
  "api "*) echo "${TAG_SHA:-$GITHUB_SHA}" ;;
  "release view")
    if [ "$MODE" = published ]; then echo '{"isDraft":false,"assets":[]}'
    elif [ "$MODE" = create ] && [ ! -e created ]; then exit 1
    else echo '{"isDraft":true,"assets":[{"name":"old.zip"},{"name":"kernel.zip"}]}'; fi ;;
  "release create") touch created ;;
  "release upload")
    if [ "$MODE" = fail ]; then exit 1; fi
    if [ "$MODE" = retry ] && [ ! -e retried ]; then touch retried; exit 1; fi ;;
  "release delete-asset"|"release edit") : ;;
  *) exit 2 ;;
esac''')

    def publish(mode, ok=True, **extra):
        return run("publish-release.sh", root, ok, MODE=mode, **extra)

    assert "release create" in publish("create")
    trace = publish("retry")
    assert trace.count("release upload") == 5 and "release delete-asset kernel-build-123 old.zip" in trace
    assert "kernel-build-123 kernel.zip" not in trace and trace.rfind("release edit") > trace.rfind("release upload")
    trace = publish("fail", False)
    assert trace.count("release upload") == 3 and "release edit" not in trace
    assert "release upload" not in publish("published")
    assert "release " not in publish("wrong", False, TAG_SHA="b"*40)

    # Exercise cache miss, verified hit and a damaged cached copy.
    apk = root / "tools.apk"
    with zipfile.ZipFile(apk, "w") as archive:
        archive.writestr("lib/arm64-v8a/libmagiskboot.so", b"tool")
    digest = hashlib.sha256(apk.read_bytes()).hexdigest()
    cache = root / "cache"
    mock("readelf", 'echo "Class: ELF64"; echo "Machine: AArch64"')
    mock("curl", 'echo download >> "$TRACE"; for arg do dest="$arg"; done; cp tools.apk "$dest"')
    helper = root / "install.sh"
    helper.write_text('set -eu\n. "$HELPERS"\ninstall_anykernel_arm64_magiskboot test "$APK_HASH" "$TOOL_HASH" tool\n')

    def install():
        return run(helper, root, APK_HASH=digest, TOOL_HASH=hashlib.sha256(b"tool").hexdigest(),
                   HELPERS=str(scripts / "lib/anykernel-helpers.sh"), MAGISK_CACHE_DIR=str(cache))

    assert "download" in install()
    assert "download" not in install()
    (cache / (digest + ".apk")).write_bytes(b"damaged")
    assert "download" in install()
    assert (root / "tool").read_bytes() == b"tool"

    previous, current = root / "previous.json", root / "current.json"
    values = dict.fromkeys("kernel_branch modules_branch kernel_commit modules_commit ksu_commit susfs_commit nomount_commit anykernel_commit clang_version".split(), "first")
    values["profile_id"] = "sample"

    def report():
        (root / "output-1").write_text("".join(f"{k}={v}\n" for k, v in values.items()))
        return subprocess.check_output(["python3", str(scripts / "upstream-report.py"), temp, previous, current], text=True)

    assert "baseline" in report()
    previous.write_text(current.read_text())
    assert "No changes" in report()
    values["kernel_commit"] = "second"
    assert "kernel_commit `first` → `second`" in report()
    assert json.loads(current.read_text())["sample"]["kernel_commit"] == "second"
print("PASS: adaptive storage, draft publication, retry limits, tag checks, APK cache and upstream diffs")
