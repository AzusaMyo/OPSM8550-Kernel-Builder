#!/usr/bin/env python3
"""Exercise the cache policy and compare retry-aware performance records."""
import json
import os
from pathlib import Path
import subprocess
import tempfile

scripts = Path(__file__).resolve().parents[1]
with tempfile.TemporaryDirectory() as tmp:
    root = Path(tmp)
    output = root / "output"
    ccache = root / "ccache"
    ccache.write_text('#!/bin/sh\necho "direct_cache_hit $HITS"\necho "cache_miss $MISSES"\n')
    ccache.chmod(0o755)
    cache = root / ".ccache"
    cache.mkdir()
    env = dict(os.environ, PATH=tmp + os.pathsep + os.environ["PATH"], GITHUB_OUTPUT=str(output),
               GITHUB_STEP_SUMMARY=str(root / "summary"), CCACHE_WEEK="prefix-W1-",
               CCACHE_KEY="prefix-W1-sources-new")

    def ready(key, hits=0, misses=100, threshold="60"):
        output.write_text("")
        subprocess.run(["bash", scripts / "check-ccache.sh"], cwd=root, check=True,
                       env=dict(env, RESTORED_KEY=key, HITS=str(hits), MISSES=str(misses),
                                REFRESH_BELOW=threshold))
        return "ready=true" in output.read_text()

    assert not ready("")
    (cache / "abcR").touch()
    assert ready("") and ready("other-root-W1-sources-old")
    assert not ready("prefix-W0-sources-new") and not ready(env["CCACHE_KEY"])
    stale = "prefix-W1-sources-old"
    assert ready(stale, 59, 41) and not ready(stale, 60, 40)
    assert not ready(stale, 0, 99) and not ready(stale, 0, 100, "0")
    assert ready(stale, 65, 35, "70")

    stamp = root / "link-start"
    for marker in ("  LTO     vmlinux.o", "  LD      vmlinux.o", "  LD      vmlinux", "  LD      out/vmlinux"):
        stamp.unlink(missing_ok=True)
        trace = f"  CC      init/main.o\n{marker}\n  MODPOST vmlinux.symvers\n"
        actual = subprocess.check_output(
            ["bash", "-c", '. "$1"; measure_kernel_link "$2"', "test", scripts / "lib/build-monitor.sh", stamp],
            input=trace, text=True)
        assert trace == actual and int(stamp.read_text()) > 0

    report = scripts / "build-report.py"
    env.update(SOC="soc", CCACHE_KEY_PREFIX="key", PROFILE_ID="phone", KSU_TYPE="None",
               KERNEL_BRANCH="17.0", CLANG_VERSION="clang-test", KERNEL_COMMIT="a",
               MODULES_COMMIT="b", GITHUB_RUN_ID="1", GITHUB_RUN_ATTEMPT="1", COMPILE_SECONDS="500")
    (root / "soc").mkdir()
    (root / "soc/build-resources.log").write_text("sample 900 50 500\nsample 850 80 450\n")
    incoming = root / "incoming"
    history = root / "history.json"

    def record(hits, folder):
        data = f"direct_cache_hit {hits}\npreprocessed_cache_hit 10\ncache_miss {90-hits}\n"
        subprocess.run(["python3", report, "record"], cwd=root, check=True, env=env, text=True, input=data)
        (incoming / folder).mkdir(parents=True)
        (root / "metrics.json").replace(incoming / folder / "metrics.json")

    def compare():
        return subprocess.check_output(["python3", report, incoming, history], cwd=root, text=True)

    record(10, "timing-1-None")
    assert "20.0%" in compare()
    assert json.loads(history.read_text())[0]["ram"] == 900
    env.update(GITHUB_RUN_ID="2", GITHUB_RUN_ATTEMPT="2", COMPILE_SECONDS="280", KERNEL_COMMIT="c")
    record(75, "timing-2-None")
    table = compare()
    assert "85.0% (+65.0 pp)" in table and "280s (-220s)" in table and "sources changed" in table
    assert len(json.loads(history.read_text())) == 1
print("PASS: ccache refresh thresholds, sampled resources, retry selection and performance history")
