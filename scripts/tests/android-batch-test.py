#!/usr/bin/env python3
"""Exercise six-job metadata and release staging with identical source commits."""
import datetime
import hashlib
import json
import os
import re
from pathlib import Path
import shutil
import subprocess
import sys
import tempfile
import zipfile

scripts = Path(__file__).resolve().parents[1]
sys.dont_write_bytecode = True
sys.path.insert(0, str(scripts))
from kernel_tuning import runtime_script

roots = ("SukiSU-Ultra-with-susfs-nomount-KPM", "BakaSU-with-susfs-nomount", "KernelSU-Next-with-susfs-nomount")
root_inputs = ("SukiSU Nova + SUSFS + NoMount + KPM (experimental)",
               "BakaSU + SUSFS + NoMount (experimental)", "KernelSU-Next + SUSFS + NoMount (experimental)")


def read_env(path):
    return dict(line.split("=", 1) for line in path.read_text().splitlines())


def pack(package, target=None, gate=True, change_line=None, detector=True, corrupt_runtime=False):
    with zipfile.ZipFile(next(package.glob("*.zip")), "w") as archive:
        android = target or package.name.split("-A")[-1]
        root = package.name.split("-", 4)[4].rsplit("-A", 1)[0]
        script = (scripts / "templates/anykernel.sh").read_text()
        script = script.replace("kernel.string=OnePlus Kernel", f"kernel.string=OnePlus Kernel ({root}) for OnePlus 12")
        for i, device in enumerate(("waffle", "OP5929L1", "OP595DL1"), 1):
            script = script.replace(f"device.name{i}=", f"device.name{i}={device}")
        script = script.replace("supported.versions=", f"supported.versions={android}")
        if change_line:
            assert change_line[0] in script
            script = script.replace(*change_line)
        archive.writestr("anykernel.sh", script)
        archive.write(scripts / "templates/detect-slot.sh", "tools/detect-slot.sh")
        detect = '=$(sh "$AKHOME/tools/detect-slot.sh");\n'
        archive.writestr("tools/ak3-core.sh", "SLOT" + detect if detector else "")
        archive.write(scripts / "templates/check-android.sh", "tools/check-android.sh")
        check = ('android_check=$(sh tools/check-android.sh "$BOOTMODE") || '
                 'abort " " "$android_check" "Android verification failed. Aborting...";\n')
        archive.writestr("META-INF/com/google/android/update-binary",
                         "slot" + detect + "do_devicecheck;\n" + (check if gate else "") + "ash anykernel.sh;\n")
        archive.write(package / "build-info.json", "build-info.json")
        archive.writestr("performance.sh", b"changed" if corrupt_runtime else runtime_script(jobs[0]["performance"]))
        archive.write(next(package.glob("Image-*")), "Image")


def checksums(package):
    files = [*package.glob("*.zip"), *package.glob("Image-*"), package / "build-info.json"]
    (package / "SHA256SUMS").write_text("".join(
        f"{hashlib.sha256(file.read_bytes()).hexdigest()}  {file.name}\n" for file in files))


with tempfile.TemporaryDirectory() as temporary:
    fixture = Path(temporary)
    packages = fixture / "packages"
    packages.mkdir()
    output = fixture / "output"
    bin_dir = fixture / "bin"
    bin_dir.mkdir()
    gh = bin_dir / "gh"
    gh.write_text('#!/bin/sh\ncat "$ARTIFACT_LIST"\n')
    gh.chmod(0o755)
    listing = fixture / "listing.json"
    env = dict(os.environ, GITHUB_RUN_ID="123", GITHUB_RUN_ATTEMPT="1", RUNNER_OS="Linux",
               SOC="sm8650", SOURCE_SLUG="crdroid", PROFILE_ID="sm8650-oneplus12-crdroid",
               ROM_GKI_MODULE_COMPAT="0", ANDROID_BATCH_BUILD="1", GH_REPO="test/test",
               GITHUB_OUTPUT=str(output), ARTIFACT_LIST=str(listing), KERNEL_COMMIT="1" * 40,
               MODULES_COMMIT="2" * 40, PATH=f"{bin_dir}{os.pathsep}{os.environ['PATH']}")
    git = bin_dir / "git"
    git.write_text(f"""#!/bin/sh
if [ "$1" = ls-remote ]; then
  echo "$*" >> "$CALLS"
  case "$*" in
    *-modules.git*) echo {'2'*40} ;;
    *) echo {'1'*40} ;;
  esac
else
  exec {shutil.which('git')} "$@"
fi
""")
    git.chmod(0o755)
    calls = fixture / "calls"
    env["GITHUB_SHA"] = "a" * 40
    plan_env = dict(env, INPUT_PERFORMANCE_PROFILE="D - Balanced", INPUT_SWAPPINESS="80",
                    INPUT_BUILD_PROFILE="SM8650 | OnePlus 12 | crDroid",
                    INPUT_CLANG_CHOICE="Recommended (auto-select based on branch)",
                    INPUT_BUILD_MODE="Full build and publish release", CALLS=str(calls),
                    MATRIX_KERNEL_BRANCHES=json.dumps(["16.0", "17.0"]),
                    MATRIX_ROOT_SOLUTIONS=json.dumps(root_inputs))
    subprocess.run(["bash", str(scripts / "plan-build.sh")], env=plan_env, check=True)
    plan = read_env(output)
    assert len(calls.read_text().splitlines()) == 5
    env["BUILD_PLAN"] = plan["matrix"]
    jobs = json.loads(plan["matrix"])["include"]
    compilers = json.loads(plan["clang_matrix"])
    assert {c["version"] for c in compilers} == {"clang-r563880c", "clang-r584948"}
    assert len(compilers) == 2 and all(len(c["pin"]) == 16 for c in compilers)
    sources = json.loads(plan["source_matrix"])
    assert [source["kernel_branch"] for source in sources] == ["16.0", "17.0"]
    assert all(source["lock"]["KERNEL_CLONE_DIR"] == "sm8650" for source in sources)
    pins = json.loads((scripts / "config/pins.json").read_text())
    for job in jobs:
        assert job["performance"]["kernel"] == {"mglru": "Enable", "rcu_lazy": "Enable"}
        assert job["performance"]["runtime"] == {"cpu_uclamp": "3", "swappiness": "80"}
        assert job["integrations"] == {
            "susfs_commit": pins["susfs"]["v24_commits"]["gki-android14-6.1"],
            "zeromount_patch_commit": "", "anykernel_commit": pins["anykernel"]["commit"],
            "kpm_enabled": job["ksu_type"].endswith("-KPM"),
        }
        assert job["nomount_commit"] == "1"*40 and len(job["ksu_commit"]) == 40
        lock = job["lock"]
        assert (lock["KERNEL_COMMIT"], lock["MODULES_COMMIT"]) == ("1"*40, "2"*40)
    expected = json.loads(plan["expected_packages"])
    assert set(expected) == {f"{root}-A{android}" for root in roots for android in ("16", "17")}
    assert len(json.loads(plan["matrix"])["include"]) == 6
    env["EXPECTED_PACKAGE_VARIANTS"] = plan["expected_packages"]
    # A manually pinned non-batch plan must never query either branch again.
    output.unlink()
    pinned = dict(plan_env, INPUT_BRANCH_MODE="manual", INPUT_KERNEL_BRANCH="16.0",
                  MATRIX_KERNEL_BRANCHES='["selected"]', MATRIX_ROOT_SOLUTIONS='["No root changes"]',
                  INPUT_OP12_A16_SOURCE_COMMITS="3"*40 + " " + "4"*40)
    subprocess.run(["bash", str(scripts / "plan-build.sh")], env=pinned, check=True)
    assert read_env(output)["source_matrix"] == "[]"
    assert read_env(output)["clang_matrix"] == "[]"
    single, = json.loads(read_env(output)["matrix"])["include"]
    assert single["variant"] == "None" and single["lock"]["ANDROID_BATCH_BUILD"] == "0"
    assert single["integrations"] == dict(susfs_commit="", zeromount_patch_commit="",
                                          anykernel_commit=pins["anykernel"]["commit"], kpm_enabled=False)
    zero = dict(pinned, MATRIX_ROOT_SOLUTIONS='["KernelSU-Next + SUSFS + ZeroMount (experimental)"]')
    subprocess.run(["bash", str(scripts / "plan-build.sh")], env=zero, check=True)
    zero_job, = json.loads(read_env(output)["matrix"])["include"]
    assert zero_job["integrations"]["zeromount_patch_commit"] == pins["zeromount"]["commit"]
    assert zero_job["integrations"]["susfs_commit"] == pins["susfs"]["ksun_zeromount_v23_commits"]["gki-android14-6.1"]
    source_file = fixture / "sources.env"
    source_file.write_text("".join(f"{k}={v}\n" for k, v in single["lock"].items()))
    del pinned["INPUT_OP12_A16_SOURCE_COMMITS"]
    pinned.update(RESOLVED_SOURCE_FILE=str(source_file), INPUT_ROOT_SOLUTION="No root changes",
                  GITHUB_ENV=str(fixture / "resolved"), GITHUB_STEP_SUMMARY=str(fixture / "summary"))
    subprocess.run(["bash", str(scripts / "resolve-profile.sh")], env=pinned, check=True)
    correct = source_file.read_text()
    source_file.write_text(correct.replace("SUPPORTED_ANDROID_VERSIONS=16", "SUPPORTED_ANDROID_VERSIONS=17"))
    mismatch = subprocess.run(["bash", str(scripts / "resolve-profile.sh")], env=pinned, capture_output=True)
    assert mismatch.returncode and b"Planned Android target differs" in mismatch.stdout
    source_file.write_text(correct)
    resolved = read_env(fixture / "resolved")
    assert resolved["KERNEL_COMMIT"] == "3"*40 and resolved["MODULES_COMMIT"] == "4"*40
    assert len(calls.read_text().splitlines()) == 5
    output.unlink()
    dynamic = dict(plan_env, MATRIX_ROOT_SOLUTIONS=json.dumps(["Official KernelSU", "KowSU", "KernelSU-Next", "BakaSU"]))
    subprocess.run(["bash", str(scripts / "plan-build.sh")], env=dynamic, check=True)
    floating = json.loads(read_env(output)["matrix"])["include"]
    assert len(floating) == 8 and all(j["ksu_commit"] == "1"*40 for j in floating)
    assert len(calls.read_text().splitlines()) == 13  # 4 branch lookups + 4 root lookups
    pinned.update(INPUT_ROOT_SOLUTION="Official KernelSU", PLANNED_ROOT_COMMIT="b"*40, PLANNED_NOMOUNT_COMMIT="")
    subprocess.run(["bash", str(scripts / "resolve-profile.sh")], env=pinned, check=True)
    assert read_env(fixture / "resolved")["KSU_COMMIT"] == "b"*40
    pinned["PLANNED_ROOT_COMMIT"] = ""
    assert subprocess.run(["bash", str(scripts / "resolve-profile.sh")], env=pinned, capture_output=True).returncode
    assert len(calls.read_text().splitlines()) == 13

    # Exercise the unified workflow inputs directly (without INPUT_BRANCH_MODE or MATRIX_*).
    unified_base = dict(env, INPUT_BUILD_PROFILE="SM8650 | OnePlus 12 | crDroid",
                        INPUT_CLANG_CHOICE="Recommended (auto-select based on branch)",
                        INPUT_BUILD_MODE="Full build and publish release", CALLS=str(calls))
    output.unlink(missing_ok=True)
    unified_batch = dict(unified_base, INPUT_KERNEL_BRANCH="Android 16 + 17 (crDroid batch)",
                         INPUT_ROOT_SOLUTION="Batch (SukiSU + BakaSU + KernelSU-Next)",
                         INPUT_ROOT_ADDONS="SUSFS + NoMount (experimental)")
    subprocess.run(["bash", str(scripts / "plan-build.sh")], env=unified_batch, check=True)
    unified_plan = read_env(output)
    assert set(json.loads(unified_plan["expected_packages"])) == set(expected)
    assert len(calls.read_text().splitlines()) == 18  # 4 branch lookups + 1 NoMount lookup

    output.unlink(missing_ok=True)
    unified_pin = dict(unified_base, INPUT_KERNEL_BRANCH="16.0",
                       INPUT_ROOT_SOLUTION="SukiSU + KPM (experimental)",
                       INPUT_ROOT_ADDONS="SUSFS + ZeroMount (experimental)",
                       INPUT_OP12_A16_SOURCE_COMMITS="3" * 40 + " " + "4" * 40)
    subprocess.run(["bash", str(scripts / "plan-build.sh")], env=unified_pin, check=True)
    unified_zero, = json.loads(read_env(output)["matrix"])["include"]
    assert unified_zero["root_solution"] == "SukiSU Ultra + SUSFS + ZeroMount + KPM (experimental)"
    assert unified_zero["lock"]["KERNEL_COMMIT"] == "3" * 40 and unified_zero["lock"]["MODULES_COMMIT"] == "4" * 40
    assert len(calls.read_text().splitlines()) == 18  # Pinned commits + pinned driver/SUSFS make zero lookups

    for bad_root, bad_addon in (
        ("No root changes", "SUSFS"),
        ("FinaSU (experimental)", "SUSFS + ZeroMount (experimental)"),
        ("Batch (SukiSU + BakaSU + KernelSU-Next)", "NoMount only (FinaSU experimental)"),
    ):
        output.unlink(missing_ok=True)
        bad_run = subprocess.run(
            ["bash", str(scripts / "plan-build.sh")],
            env=dict(unified_base, INPUT_KERNEL_BRANCH="Auto (recommended)",
                     INPUT_ROOT_SOLUTION=bad_root, INPUT_ROOT_ADDONS=bad_addon),
            capture_output=True,
        )
        assert bad_run.returncode != 0 and not output.exists()
    assert len(calls.read_text().splitlines()) == 18  # Invalid root+addon pairs fail before any git call
    # Generic source pairs must belong to the selected repos and branches.
    curl = bin_dir / "curl"
    curl.write_text("""#!/bin/sh
printf '{"status":"%s","merge_base_commit":{"sha":"%s"}}' "$ANCESTRY" "$ANCESTOR"
""")
    curl.chmod(0o755)
    generic = dict(unified_base, INPUT_BUILD_PROFILE="SM8550 | OnePlus 11 / 12R | crDroid",
                   INPUT_ROOT_SOLUTION="No root changes", INPUT_KERNEL_BRANCH="17.0",
                   INPUT_SOURCE_COMMITS="3"*40 + " " + "2"*40, ANCESTRY="ahead", ANCESTOR="3"*40,
                   INPUT_CLANG_CHOICE="clang-r563880c (Android 16 / LineageOS 23.2+ era)")

    def pinned_plan(success, **changes):
        output.unlink(missing_ok=True)
        result = subprocess.run(["bash", str(scripts / "plan-build.sh")], env={**generic, **changes},
                                text=True, capture_output=True)
        assert (result.returncode == 0) == success and output.exists() == success, result
        if success:
            assert "recommended compiler is clang-r584948" in result.stdout
            planned = json.loads(read_env(output)["matrix"])["include"][0]["lock"]
            assert (planned["KERNEL_COMMIT"], planned["MODULES_COMMIT"]) == ("3"*40, "2"*40)

    pinned_plan(True)
    pinned_plan(False, ANCESTRY="diverged")
    pinned_plan(False, ANCESTOR="a"*40)
    pinned_plan(False, INPUT_KERNEL_BRANCH="Auto (recommended)")
    pinned_plan(False, INPUT_KERNEL_BRANCH="Android 16 + 17 (crDroid batch)")
    pinned_plan(False, INPUT_OP12_A16_SOURCE_COMMITS=generic["INPUT_SOURCE_COMMITS"])
    pinned_plan(False, INPUT_SOURCE_COMMITS="3"*40)
    # Reviewed ROM pairs may predate a branch rewrite. Resolve them without
    # consulting today's tips, and check the same metadata in the build job.
    catalog = json.loads((scripts / "config/rom-releases.json").read_text())
    profiles = {p["profile_id"]: p for p in json.loads((scripts / "config/profiles.json").read_text())["profiles"]}
    before = calls.read_bytes()
    for release, entry in catalog.items():
        assert re.fullmatch(r"crDroid-\d+\.\d+-\d{8}-[a-z0-9]+", release)
        _, version, date, device = release.split("-")
        datetime.datetime.strptime(date, "%Y%m%d")
        profile = profiles[entry["profile"]]
        assert entry["branch"] == {"12": "16.0", "13": "17.0"}[version.split(".")[0]]
        assert re.fullmatch("[0-9a-f]{64}", entry["manifest_sha256"])
        for field in ("kernel", "modules"):
            assert re.fullmatch("[0-9a-f]{40}", entry[field])
        assert device in profile["device_codenames"].split() and profile["kernel_source"] == "crdroidandroid"
        if device != profile["device_codenames"]:
            assert device in profile["device_names_by_codename"][device].split()

    for release, devices in (
        ("crDroid-13.1-20261130-salami", "salami OP591BL1 OP594DL1"),
        ("crDroid-13.2-20261214-aston", "aston OP5D35L1"),
        ("crDroid-12.14-20261119-benz", "benz OP5D3FL1 CPH2613"),
        ("crDroid-12.12-20260915-waffle", "waffle OP5929L1 OP595DL1"),
    ):
        entry = catalog[release]
        rom_env = dict(unified_base, INPUT_BUILD_PROFILE=profiles[entry["profile"]]["name"],
                       INPUT_KERNEL_BRANCH=entry["branch"], INPUT_ROOT_SOLUTION="No root changes",
                       INPUT_SOURCE_COMMITS=release)
        output.unlink(missing_ok=True)
        subprocess.run(["bash", str(scripts / "plan-build.sh")], env=rom_env, check=True)
        job, = json.loads(read_env(output)["matrix"])["include"]
        lock = job["lock"]
        assert lock["ROM_RELEASE"] == release and lock["DEVICE_NAMES"] == devices
        assert lock["DEVICE_CODENAMES"] == devices.split()[0]
        assert (lock["KERNEL_COMMIT"], lock["MODULES_COMMIT"]) == (entry["kernel"], entry["modules"])
        source_file.write_text("".join(f"{k}={v}\n" for k, v in lock.items()))
        del rom_env["INPUT_SOURCE_COMMITS"]
        rom_env.update(RESOLVED_SOURCE_FILE=str(source_file), GITHUB_ENV=str(fixture / "resolved"),
                       GITHUB_STEP_SUMMARY=str(fixture / "summary"))
        subprocess.run(["bash", str(scripts / "resolve-profile.sh")], env=rom_env, check=True)
        resolved = read_env(fixture / "resolved")
        assert all(resolved[k] == v for k, v in lock.items())
        source_file.write_text(source_file.read_text().replace(entry["modules"], "e"*40))
        result = subprocess.run(["bash", str(scripts / "resolve-profile.sh")], env=rom_env, capture_output=True)
        assert result.returncode and b"do not match ROM release" in result.stdout

    for invalid in (
        dict(INPUT_SOURCE_COMMITS="crDroid-13.1-20000101-salami"),
        dict(INPUT_SOURCE_COMMITS="crDroid-13.1-20261130-salami\nEXTRA=true"),
        dict(INPUT_KERNEL_BRANCH="16.0"),
        dict(INPUT_BUILD_PROFILE="SM8650 | OnePlus 12 | crDroid"),
        dict(INPUT_KERNEL_BRANCH="Auto (recommended)"),
        dict(INPUT_KERNEL_BRANCH="Android 16 + 17 (crDroid batch)"),
        dict(INPUT_OP12_A16_SOURCE_COMMITS="3"*40 + " " + "4"*40),
    ):
        pinned_plan(False, **{"INPUT_SOURCE_COMMITS": "crDroid-13.1-20261130-salami", **invalid})
    assert calls.read_bytes() == before
    names, diagnostics, caches, shared_caches = set(), set(), set(), set()
    for root in roots:
        for android in ("16", "17"):
            metadata = fixture / "env"
            output = fixture / "output"
            metadata.unlink(missing_ok=True)
            output.unlink(missing_ok=True)
            env.update(KSU_TYPE=root, KERNEL_BRANCH=f"{android}.0", SUPPORTED_ANDROID_VERSIONS=android,
                       CLANG_VERSION="clang-r563880c" if android == "16" else "clang-r584948",
                       GITHUB_ENV=str(metadata), GITHUB_OUTPUT=str(output))
            subprocess.run(["bash", str(scripts / "set-build-metadata.sh")], env=env, check=True)
            values = read_env(metadata)
            name = values["ARTIFACT_NAME"]
            assert name.endswith(f"-{root}-A{android}")
            assert read_env(output)["artifact_name"] == name
            names.add(name)
            diagnostics.add(values["DIAGNOSTICS_NAME"])
            caches.add(values["CCACHE_KEY_PREFIX"])
            shared_caches.add(values["CCACHE_SHARED_PREFIX"])
            package = packages / name
            package.mkdir()
            # A16/A17 can have identical kernel commits and timestamps. The
            # Android label must still preserve both ZIPs, Images and manifests.
            stem = f"profile_{root}_111111111111_20261105_000000_A{android}"
            job = next(j for j in jobs if j["variant"] == f"{root}-A{android}")
            lock = job["lock"]
            info = {**job["integrations"], "performance": job["performance"], "profile_id": env["PROFILE_ID"], "soc": "sm8650", "target": "OnePlus 12",
                    "device_codenames": ["waffle"], "accepted_device_ids": ["waffle", "OP5929L1", "OP595DL1"],
                    "branch": f"{android}.0", "modules_branch": f"{android}.0", "modules_commit": "2"*40,
                    "nomount_commit": "1"*40,
                    "kernelsu_commit": next(j["ksu_commit"] for j in jobs if j["ksu_type"] == root),
                    "builder_commit": env["GITHUB_SHA"], "clang": lock["CLANG_VERSION"],
                    "rom_release": "", "rom_gki_module_compat": False, "supported_android_versions": android, "root_solution": root,
                    "kernel_commit": "1" * 40, "android_batch_build": True}
            (package / "build-info.json").write_text(json.dumps(info))
            (package / f"Image-{stem}").write_bytes(b"same kernel source commit")
            (package / f"{stem}.zip").touch()
            pack(package)
            (package / "release-notes.md").write_text(f"## Build profile\n\nAndroid target: {android}\n")
            checksums(package)
    assert len(names) == len(diagnostics) == len(caches) == 6
    assert len(shared_caches) == 2

    # Non-batch callers keep their previous artifact names. Invalid batch
    # versions fail before exporting metadata to another workflow step.
    metadata.unlink()
    env.update(ANDROID_BATCH_BUILD="0")
    subprocess.run(["bash", str(scripts / "set-build-metadata.sh")], env=env, check=True)
    assert read_env(metadata)["ARTIFACT_NAME"] == f"kernel-package-123-1-{roots[-1]}"
    first_key = read_env(metadata)["CCACHE_KEY"]
    metadata.unlink()
    tuned_env = dict(env, PERFORMANCE_PLAN=json.dumps(jobs[0]["performance"]))
    subprocess.run(["bash", str(scripts / "set-build-metadata.sh")], env=tuned_env, check=True)
    assert read_env(metadata)["CCACHE_KEY"] != first_key
    metadata.unlink()
    env["GITHUB_RUN_ATTEMPT"] = "2"
    subprocess.run(["bash", str(scripts / "set-build-metadata.sh")], env=env, check=True)
    assert read_env(metadata)["CCACHE_KEY"] == first_key
    metadata.unlink()
    env["MODULES_COMMIT"] = "3" * 40
    subprocess.run(["bash", str(scripts / "set-build-metadata.sh")], env=env, check=True)
    assert read_env(metadata)["CCACHE_KEY"] != first_key
    metadata.unlink()
    env.update(ANDROID_BATCH_BUILD="1", SUPPORTED_ANDROID_VERSIONS="15")
    invalid = subprocess.run(["bash", str(scripts / "set-build-metadata.sh")], env=env, capture_output=True)
    assert invalid.returncode != 0 and not metadata.exists()

    original = next(package for package in packages.iterdir() if package.name.endswith("-A17"))
    newer = packages / original.name.replace("123-1-", "123-2-", 1)
    shutil.copytree(original, newer)
    change = next(newer.glob("Image-*"))
    change.write_bytes(b"Image rebuilt on attempt two")
    pack(newer)
    checksums(newer)
    artifact_names = sorted(package.name for package in packages.iterdir())
    artifact_records = [{"id": index, "name": name, "expired": False}
                        for index, name in enumerate(artifact_names, start=1)]
    artifact_records.append({"id": 99, "name": newer.name.replace("123-2-", "123-3-"), "expired": True})

    def select(records, package_variants):
        listing.write_text(json.dumps([{"artifacts": records[:3]}, {"artifacts": records[3:]}]))
        output.unlink(missing_ok=True)
        return subprocess.run(["bash", str(scripts / "select-release-artifacts.sh")],
                              env=dict(env, EXPECTED_PACKAGE_VARIANTS=json.dumps(package_variants)),
                              capture_output=True)

    result = select(artifact_records, expected)
    assert result.returncode == 0, result.stderr
    selection = read_env(output)
    assert selection["download_path"] == "release-packages"
    assert len(selection["artifact_ids"].split(",")) == 6
    env["RELEASE_ARTIFACTS"] = selection["artifacts"]
    selected = json.loads(selection["artifacts"])
    assert newer.name in [record["name"] for record in selected]
    assert original.name not in [record["name"] for record in selected]

    assets = fixture / "assets"
    subprocess.run(["bash", str(scripts / "stage-release-assets.sh"), str(packages), str(assets)],
                   env=env, check=True, stdout=subprocess.DEVNULL)
    assert len(list(assets.glob("*.zip"))) == len(list(assets.glob("Image-*"))) == 6
    assert len(list(assets.glob("build-info-*.json"))) == len(list(assets.glob("SHA256SUMS-*"))) == 6
    assert (assets / change.name).read_bytes() == b"Image rebuilt on attempt two"
    for name in names:
        variant = name.removeprefix("kernel-package-123-1-")
        info = json.loads((assets / f"build-info-{variant}.json").read_text())
        assert variant.endswith(f'-A{info["supported_android_versions"]}')
        assert f"## {variant}\n" in (assets / "release-notes.md").read_text()
        subprocess.run(["sha256sum", "--check", f"SHA256SUMS-{variant}"], cwd=assets,
                       check=True, stdout=subprocess.DEVNULL)

    corrupt = fixture / "corrupt"
    shutil.copytree(packages, corrupt)
    next((corrupt / newer.name).glob("Image-*")).write_bytes(b"corrupted Image")
    result = subprocess.run(["bash", str(scripts / "stage-release-assets.sh"), str(corrupt), str(fixture / "bad-assets")],
                            env=env, capture_output=True)
    assert result.returncode != 0 and b"SHA-256 verification failed" in result.stdout
    assert not (fixture / "bad-assets").exists()

    def reject():
        checksums(newer)
        test = subprocess.run(["bash", str(scripts / "stage-release-assets.sh"), str(packages),
                               str(fixture / "rejected")], env=env, capture_output=True)
        assert test.returncode and not (fixture / "rejected").exists(), test

    pack(newer, target="16")
    reject()
    pack(newer, gate=False)
    reject()
    for mutation in (("do.devicecheck=1", "do.devicecheck=0"), ("name1=waffle", "name1=salami"),
                     ("device.name4=", "device.name4=extra"), ("BLOCK=boot;", "BLOCK=init_boot;"),
                     ("SLOT_SELECT=active;", "SLOT_SELECT=inactive;"), ("IS_SLOT_DEVICE=1", "IS_SLOT_DEVICE=0")):
        pack(newer, change_line=mutation)
        reject()
    pack(newer, corrupt_runtime=True)
    reject()
    pack(newer, detector=False)
    reject()
    manifest = newer / "build-info.json"
    saved = manifest.read_bytes()
    for key in ("rom_release", "kernelsu_commit", "nomount_commit", "modules_commit", "kernel_commit", "builder_commit", "profile_id", "root_solution",
                "supported_android_versions", "accepted_device_ids", "anykernel_commit", "susfs_commit",
                "zeromount_patch_commit", "kpm_enabled", "performance"):
        manifest.write_text(json.dumps({**json.loads(saved), key: not json.loads(saved)[key] if key == "kpm_enabled" else "0" * 40}))
        pack(newer)
        reject()
    manifest.write_text("{")
    pack(newer)
    reject()
    manifest.write_bytes(saved)
    pack(newer)
    manifest.write_bytes(saved + b" ")
    reject()
    manifest.write_bytes(saved)
    change.write_bytes(b"other")
    reject()
    next(newer.glob("*.zip")).write_bytes(b"bad ZIP")
    reject()
    pack(newer)
    checksums(newer)

    collisions = fixture / "collisions"
    for record in selected:
        target = collisions / record["name"]
        shutil.copytree(packages / record["name"], target)
        next(target.glob("*.zip")).rename(target / "duplicate.zip")
        checksums(target)
    result = subprocess.run(["bash", str(scripts / "stage-release-assets.sh"), str(collisions), str(fixture / "collision-assets")],
                            env=env, capture_output=True)
    assert result.returncode != 0 and b"name collision" in result.stdout

    result = select([record for record in artifact_records if "A16" not in record["name"]], expected)
    assert result.returncode != 0 and b"Missing release package" in result.stderr
    result = select(artifact_records, [selected[0]["variant"]])
    assert result.returncode == 0, result.stderr
    assert read_env(output)["download_path"] == f"release-packages/{selected[0]['name']}"

print("PASS: build plan, stable cache keys, cross-attempt package selection, integrity and collision checks")
