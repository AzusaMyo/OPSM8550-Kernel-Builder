#!/usr/bin/env python3
"""Validate the complete selection against the plan, then stream each archive."""
import json
import os
from pathlib import Path
import sys
import zipfile

sys.dont_write_bytecode = True
from kernel_tuning import runtime_script


TEMPLATES = Path(__file__).parent / "templates"


def verify_installer(script, info):
    android = info["supported_android_versions"]
    devices = info["accepted_device_ids"]
    if android not in ("12", "13", "14", "15", "16", "17") or not 1 <= len(devices) <= 7:
        raise ValueError("invalid device list or Android target")
    properties = {"kernel.string": f"OnePlus Kernel ({info['root_solution']}) for {info['target']}",
                  "supported.versions": android}
    properties.update({f"device.name{i}": device for i, device in enumerate(devices, 1)})
    # Compare all bytes, including unused device slots and the active-boot guard.
    lines = (TEMPLATES / "anykernel.sh").read_text().splitlines()
    for i, line in enumerate(lines):
        key = line.partition("=")[0]
        if key in properties:
            lines[i] = f"{key}={properties.pop(key)}"
    if properties or script != ("\n".join(lines) + "\n").encode():
        raise ValueError("AnyKernel installer differs from the planned device, Android or boot template")


def verify_zip(package, info):
    path, = package.glob("*.zip")
    image, = package.glob("Image-*")
    expected = {"Image": image, "build-info.json": package / "build-info.json"}
    for helper in ("check-android.sh", "detect-slot.sh"):
        expected[f"tools/{helper}"] = TEMPLATES / helper
    with zipfile.ZipFile(path) as archive:
        names = archive.namelist()
        runtime = runtime_script(info["performance"])
        if names.count("performance.sh") != int(bool(runtime)):
            raise ValueError("unexpected or missing performance.sh")
        if runtime and (archive.getinfo("performance.sh").file_size != len(runtime)
                        or archive.read("performance.sh") != runtime):
            raise ValueError("runtime settings differ from the build plan")
        updater = "META-INF/com/google/android/update-binary"
        for name in ("anykernel.sh", updater, "tools/ak3-core.sh"):
            if names.count(name) != 1 or archive.getinfo(name).file_size > 1024 * 1024:
                raise ValueError(f"missing, duplicate or oversized {name}")
        verify_installer(archive.read("anykernel.sh"), info)
        for file, variable in ((updater, "slot"), ("tools/ak3-core.sh", "SLOT")):
            detect = f'{variable}=$(sh "$AKHOME/tools/detect-slot.sh");'.encode()
            if archive.read(file).count(detect) != 1:
                raise ValueError(f"slot detector missing or duplicated in {file}")
        gate = (b'do_devicecheck;\nandroid_check=$(sh tools/check-android.sh "$BOOTMODE") || '
                b'abort " " "$android_check" "Android verification failed. Aborting...";\n')
        installer = archive.read(updater)
        if installer.count(gate) != 1 or installer.find(b"\nash anykernel.sh;") < installer.index(gate):
            raise ValueError("missing Android verification before installation")
        for name, local in expected.items():
            if names.count(name) != 1 or archive.getinfo(name).file_size != local.stat().st_size:
                raise ValueError(f"missing, duplicate or wrong size for {name}")
        for entry in archive.infolist():
            # Reading every entry through EOF also verifies its ZIP CRC.
            with archive.open(entry) as stream:
                if entry.filename in expected:
                    with expected[entry.filename].open("rb") as local:
                        while chunk := stream.read(1024 * 1024):
                            if local.read(len(chunk)) != chunk:
                                raise ValueError(f"embedded {entry.filename} differs")
                else:
                    while stream.read(1024 * 1024):
                        pass


def verify():
    jobs = json.loads(os.environ["BUILD_PLAN"])["include"]
    selected = json.loads(os.environ["RELEASE_ARTIFACTS"])
    plan = {job["variant"]: job for job in jobs}
    if not jobs or len(plan) != len(jobs) or sorted(plan) != sorted(a["variant"] for a in selected):
        raise ValueError("selection differs from the build plan")
    sources = {}
    for record in selected:
        job = plan[record["variant"]]
        lock = job["lock"]
        pair = (lock["KERNEL_COMMIT"], lock["MODULES_COMMIT"])
        if sources.setdefault(lock["KERNEL_BRANCH"], pair) != pair:
            raise ValueError("inconsistent branch commits")
        package = Path(sys.argv[1]) / record["name"]
        info = json.loads((package / "build-info.json").read_text())
        if not isinstance(info, dict):
            raise ValueError(f"{record['variant']} manifest must be a JSON object")
        expected = dict(performance=job["performance"], profile_id=lock["PROFILE_ID"], target=lock["TARGET_NAME"], soc=lock["SOC"],
                        device_codenames=lock["DEVICE_CODENAMES"].split(" "),
                        accepted_device_ids=lock["DEVICE_NAMES"].split(" "),
                        supported_android_versions=lock["SUPPORTED_ANDROID_VERSIONS"],
                        android_batch_build=lock["ANDROID_BATCH_BUILD"] == "1",
                        rom_gki_module_compat=lock["ROM_GKI_MODULE_COMPAT"] == "1",
                        rom_release=lock["ROM_RELEASE"],
                        branch=lock["KERNEL_BRANCH"], modules_branch=lock["MODULES_BRANCH"],
                        kernel_commit=pair[0], modules_commit=pair[1], clang=lock["CLANG_VERSION"],
                        root_solution=job["ksu_type"], kernelsu_commit=job["ksu_commit"],
                        nomount_commit=job["nomount_commit"], builder_commit=os.environ["GITHUB_SHA"])
        for key in ("susfs_commit", "zeromount_patch_commit", "anykernel_commit", "kpm_enabled"):
            expected[key] = job["integrations"][key]
        for key, value in expected.items():
            if type(info.get(key)) is not type(value) or info[key] != value:
                raise ValueError(f"{record['variant']} differs from plan for {key}")
        verify_zip(package, info)


try:
    verify()
except (ValueError, KeyError, OSError, zipfile.BadZipFile) as error:
    sys.exit(f"::error::Invalid release package: {error}")
