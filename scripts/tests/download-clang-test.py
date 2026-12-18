#!/usr/bin/env python3
"""Model HTTP-success truncation and verify retry/atomic toolchain installation."""
import io
import gzip
import os
from pathlib import Path
import subprocess
import shutil
import tarfile
import tempfile

downloader = Path(__file__).resolve().parents[1] / "download-clang.sh"
with tempfile.TemporaryDirectory() as temporary:
    root = Path(temporary)
    mocks = root / "bin"
    mocks.mkdir()
    tools = "clang clang++ llvm-nm ld.lld llvm-ar llvm-objcopy llvm-objdump llvm-readelf llvm-strip".split()
    for kind, rev in (("valid", "r584948"), ("wrong", "r563880c")):
        with tarfile.open(root / f"{kind}.tar.gz", "w:gz") as archive:
            files = {f"bin/{name}": f"#!/bin/sh\necho Android based on {rev} clang version 22\n" for name in tools}
            files["AndroidVersion.txt"] = "22.0.0\nbased on r584948\n"
            for path, content in files.items():
                entry = tarfile.TarInfo(path)
                entry.size, entry.mode = len(content), 0o755
                archive.addfile(entry, io.BytesIO(content.encode()))
    data = (root / "valid.tar.gz").read_bytes()
    (root / "truncated.tar.gz").write_bytes(data[:len(data) // 2])
    # gzip is valid, but its inner tar is incomplete.
    (root / "bad-tar.tar.gz").write_bytes(gzip.compress(b"not a tar archive"))
    with tarfile.open(root / "missing-tool.tar.gz", "w:gz"):
        pass
    (mocks / "curl").write_text('''#!/bin/sh
count=0
[ ! -f "$TEST_ROOT/count" ] || count=$(cat "$TEST_ROOT/count")
count=$((count + 1))
echo "$count" > "$TEST_ROOT/count"
while [ "$#" -gt 0 ]; do
  case "$1" in -o) output=$2; shift ;; esac
  shift
done
case "$TEST_MODE:$count" in
  wrong:*) archive=wrong ;;
  transport:*) exit 22 ;;
  recover:1|truncated:*) archive=truncated ;;
  recover:2|bad-tar:*) archive=bad-tar ;;
  recover:3|missing-tool:*) archive=missing-tool ;;
  *) archive=valid ;;
esac
cp "$TEST_ROOT/$archive.tar.gz" "$output"
''')
    (mocks / "sleep").write_text("#!/bin/sh\nexit 0\n")
    for script in mocks.iterdir():
        script.chmod(0o755)
    for mode, attempts, success in (("recover", 4, True), ("valid", 1, True),
                                    ("truncated", 5, False), ("bad-tar", 5, False),
                                    ("missing-tool", 5, False), ("wrong", 5, False), ("transport", 5, False)):
        target = root / "toolchains/clang-r584948"
        if target.exists():
            shutil.rmtree(target)
        target.mkdir(parents=True, exist_ok=True)
        (target / "old-cache").write_text("preserve until replacement is ready")
        (root / "count").unlink(missing_ok=True)
        env = dict(os.environ, GITHUB_OUTPUT=str(root / "output"), TEST_ROOT=str(root), TEST_MODE=mode, CLANG_VERSION="clang-r584948",
                   PATH=f"{mocks}:{os.environ['PATH']}")
        result = subprocess.run(["bash", str(downloader)], cwd=root, env=env,
                                text=True, capture_output=True)
        assert (result.returncode == 0) == success, result
        assert int((root / "count").read_text()) == attempts
        assert (target / "old-cache").exists() != success
        if success:
            assert (root / "output").read_text().strip() == "clang_downloaded=true"
            (root / "output").write_text("")
            subprocess.run(["bash", str(downloader)], cwd=root, env=env, check=True, capture_output=True)
            assert not (root / "output").read_text() and int((root / "count").read_text()) == attempts
            for damaged in ("bin/llvm-nm", "bin/ld.lld", "AndroidVersion.txt"):
                (target / damaged).unlink()
                subprocess.run(["bash", str(downloader)], cwd=root, env=env, check=True, capture_output=True)
                assert (target / damaged).is_file()
            assert int((root / "count").read_text()) == attempts + 3
            (root / "output").write_text("")
        assert not list((root / "toolchains").glob(".*")), "staging files must be cleaned"

print("PASS: truncated HTTP-success archives, tar/tool validation, bounded retries, staged installation")

# Require the two workers to rendezvous, without assuming a particular launch order.
with tempfile.TemporaryDirectory() as temporary:
    root = Path(temporary)
    prepare = root / "prepare-build-inputs.sh"
    shutil.copyfile(downloader.with_name(prepare.name), prepare)
    for worker, peer in (("download-clang", "clone-sources"), ("clone-sources", "download-clang")):
        (root / f"{worker}.sh").write_text(f"""
touch {worker}.started
for i in {{1..100}}; do
  if [[ -f {peer}.started ]]; then
    touch {worker}.done
    if [[ "$FAIL" == {worker} ]]; then exit 17; fi
    exit 0
  fi
  sleep 0.05
done
exit 99
""")
    for fail in ("", "clone-sources", "download-clang"):
        for marker in [*root.glob("*.started"), *root.glob("*.done")]:
            marker.unlink()
        env = dict(os.environ, BUILD_MODE="Full build (artifact only)", FAIL=fail,
                   GITHUB_STEP_SUMMARY=str(root / "summary"))
        result = subprocess.run(["bash", str(prepare)], cwd=root, env=env, timeout=15)
        assert result.returncode == (17 if fail else 0)
        assert len(list(root.glob("*.done"))) == 2
print("PASS: parallel input preparation and failure propagation from either worker")
