#!/usr/bin/env python3
"""Validate the complete selection against the plan, then stream each archive."""
import json
import os
from pathlib import Path
import sys
import zipfile


def verify_zip(package):
    path, = package.glob("*.zip")
    image, = package.glob("Image-*")
    expected = {"Image": image, "build-info.json": package / "build-info.json"}
    with zipfile.ZipFile(path) as archive:
        names = archive.namelist()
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
        expected = dict(profile_id=lock["PROFILE_ID"], target=lock["TARGET_NAME"], soc=lock["SOC"],
                        device_codenames=lock["DEVICE_CODENAMES"].split(" "),
                        accepted_device_ids=lock["DEVICE_NAMES"].split(" "),
                        supported_android_versions=lock["SUPPORTED_ANDROID_VERSIONS"],
                        android_batch_build=lock["ANDROID_BATCH_BUILD"] == "1",
                        rom_gki_module_compat=lock["ROM_GKI_MODULE_COMPAT"] == "1",
                        branch=lock["KERNEL_BRANCH"], modules_branch=lock["MODULES_BRANCH"],
                        kernel_commit=pair[0], modules_commit=pair[1], clang=lock["CLANG_VERSION"],
                        root_solution=job["ksu_type"], kernelsu_commit=job["ksu_commit"],
                        nomount_commit=job["nomount_commit"], builder_commit=os.environ["GITHUB_SHA"])
        for key, value in expected.items():
            if type(info.get(key)) is not type(value) or info[key] != value:
                raise ValueError(f"{record['variant']} differs from plan for {key}")
        verify_zip(package)


try:
    verify()
except (ValueError, KeyError, OSError, zipfile.BadZipFile) as error:
    sys.exit(f"::error::Invalid release package: {error}")
