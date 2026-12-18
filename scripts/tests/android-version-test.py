#!/usr/bin/env python3
"""Exercise the actual patched updater with a mock installed system and boot properties."""
import os
from pathlib import Path
import subprocess
import tempfile

scripts = Path(__file__).resolve().parents[1]
with tempfile.TemporaryDirectory() as temporary:
    root = Path(temporary)
    tools = root / "tools"
    tools.mkdir()
    installer = root / "updater"
    installer.write_text("""
ui_print() { echo "$*"; }
abort() { echo "$*"; exit 97; }
do_devicecheck() { :; }
do_devicecheck;
do_versioncheck;
echo install
""")
    patch = ["bash", "-ec", '. "$1"; install_android_check "$2" "$3" "$4"', "test",
             str(scripts / "lib/anykernel-helpers.sh"), str(installer),
             str(scripts / "templates/check-android.sh"), str(tools)]
    subprocess.run(patch, check=True)
    checker = tools / "check-android.sh"
    # Rewrite only fixture paths. Production has no override for ROM metadata.
    checker.write_text(checker.read_text().replace(" /system", " ./system"))
    getprop = tools / "getprop"
    getprop.write_text("""#!/bin/sh
case "$1" in
  ro.build.version.release) echo "$RELEASE" ;;
  ro.build.version.sdk) echo "$SDK" ;;
esac
""")
    getprop.chmod(0o755)
    system = root / "system/build.prop"
    nested = root / "system_root/system/build.prop"
    for file in (system, nested):
        file.parent.mkdir(parents=True)

    def run(target, ok, props="", boot=False, release="17", sdk="37", path=system):
        for file in (system, nested):
            file.unlink(missing_ok=True)
        if props:
            path.write_text(props)
        (root / "anykernel.sh").write_text(f"supported.versions={target}\n")
        env = dict(os.environ, PATH=f"{tools}:{os.environ['PATH']}", BOOTMODE=str(boot).lower(),
                   RELEASE=release, SDK=sdk)
        result = subprocess.run(["sh", str(installer)], cwd=root, env=env, text=True, capture_output=True)
        assert result.returncode == (0 if ok else 97), (target, props, result)
        assert ("install" in result.stdout.splitlines()) == ok, result

    def pair(release, sdk):
        return f"ro.build.version.release={release}\nro.build.version.sdk={sdk}\n"

    for android, api in ((12, 31), (12, 32), (13, 33), (14, 34), (15, 35), (16, 36), (17, 37)):
        run(android, True, pair(android, api))
        run(android, False, pair(android, api + 2))
        run(android, True, boot=True, release=str(android), sdk=str(api))
    run(12, True, pair("12L", 32))
    run(12, False, pair("12L", 31))
    run(16, True, pair("16.0.0", 36).replace("ro.build.", "ro.system.build."), path=nested)
    run(16, True, pair(16, 36) + "ro.vendor.build.version.sdk=34\n")
    run(17, False, pair(16, 36))
    run(16, False, pair(17, 37))
    run(17, False, pair(16, 36), boot=True)
    run(17, False)  # Recovery getprop alone must never be accepted.
    run(17, False, "ro.build.version.release=17\n")
    run(17, False, "ro.build.version.sdk=37\n")
    run(17, False, pair(17, 37) + "ro.system.build.version.sdk=36\n")
    run(17, False, pair(17, 37) + "ro.build.version.release=16\n")
    for invalid in ("17beta", "170", "17.", "17.1beta", "17.0.0.0", ""):
        run(17, False, pair(invalid, 37))
    for target in ("", "16-17", "16,17", "17\nsupported.versions=", "17\nsupported.versions=17"):
        run(target, False, pair(17, 37))
    installer.write_text("changed_devicecheck;\ndo_versioncheck;\n")
    assert subprocess.run(patch, capture_output=True).returncode != 0

print("PASS: Android release/SDK checks in recovery and boot mode, malformed targets and upstream drift")
