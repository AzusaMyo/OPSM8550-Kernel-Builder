#!/usr/bin/env python3
"""Exercise both menus, preset overrides, Kconfig round-trips and Android node handling."""
import json
import os
from pathlib import Path
import re
import subprocess
import sys
import tempfile

scripts = Path(__file__).resolve().parents[1]
sys.dont_write_bytecode = True
sys.path.insert(0, str(scripts))
from kernel_tuning import MENU, resolve, configure, runtime_script

workflows = scripts.parent / ".github/workflows"
main = (workflows / "build.yml").read_text()
advanced = (workflows / "build-advanced.yml").read_text()
choices = {"performance_profile": list(MENU["profiles"])}
for section in ("kernel", "runtime"):
    for key, values in MENU[section].items():
        choices[key] = ["Preset", "Stock", *values]
call, dispatch = main.split("  workflow_dispatch:\n", 1)
dispatch = dispatch.split("\npermissions:", 1)[0]
advanced_menu = advanced.split("  workflow_dispatch:\n", 1)[1].split("\npermissions:", 1)[0]


def check_dropdown(menu, key, values):
    block = re.search(rf"^      {key}:\n((?:        .+\n)+)", menu, re.M)[1]
    assert f"default: {values[0]}\n" in block
    assert [item.strip('"') for item in re.findall(r"^          - (.+)$", block, re.M)] == values


check_dropdown(dispatch, "performance_profile", ["Stock", "A - Daily", "B - Gaming", "C - Battery", "D - Balanced"])
for key, values in choices.items():
    if key != "performance_profile":
        assert f"      {key}:\n" not in dispatch
    check_dropdown(advanced_menu, key, values)
    assert f"      {key}:\n        type: string\n        default: {values[0]}\n" in call
    assert "INPUT_" + key.upper() + ": ${{ inputs." + key + " || '" + values[0] + "' }}" in main
    assert "      " + key + ": ${{ inputs." + key + " }}" in advanced
    for value in values:
        resolve({"INPUT_" + key.upper(): value})
    try:
        resolve({"INPUT_" + key.upper(): "bad\nINPUT_MGLRU=Enable"})
        raise AssertionError(f"accepted invalid {key}")
    except ValueError:
        pass

stock = resolve({})
assert stock == dict(profile="Stock", tag="", kernel={}, runtime={})
assert not runtime_script(stock)
plans = [resolve({"INPUT_PERFORMANCE_PROFILE": p}) for p in MENU["profiles"] if p != "Stock"]
assert len({p["tag"] for p in plans}) == 5
assert all(p["kernel"]["mglru"] == "Enable" for p in plans)
assert plans[1]["runtime"]["cpu_uclamp"] == "10"
assert plans[2]["kernel"]["rcu_lazy"] == "Enable" and not plans[2]["runtime"]
assert plans[3]["runtime"]["cpu_uclamp"] == "3"
overrides = resolve(dict(INPUT_PERFORMANCE_PROFILE="D - Balanced", INPUT_MGLRU="Stock",
                         INPUT_RCU_LAZY="Disable", INPUT_CPU_UCLAMP="Stock", INPUT_SWAPPINESS="80"))
assert overrides["kernel"] == {"rcu_lazy": "Disable"} and overrides["runtime"] == {"swappiness": "80"}
assert overrides["tag"] != plans[3]["tag"]

with tempfile.TemporaryDirectory() as tmp:
    root = Path(tmp)
    config = root / ".config"
    original = """CONFIG_MODULES=y
CONFIG_MODVERSIONS=y
CONFIG_CFI_CLANG=y
CONFIG_MODULE_SIG_PROTECT=y
CONFIG_LRU_GEN=y
# CONFIG_LRU_GEN_ENABLED is not set
CONFIG_RCU_LAZY=y
CONFIG_RCU_LAZY_DEFAULT_OFF=y
CONFIG_LTO_CLANG_FULL=y
CONFIG_DEBUG_PREEMPT=y
CONFIG_DEFAULT_CUBIC=y
"""
    config.write_text(original)
    configure(stock, config, True)
    assert config.read_text() == original
    for plan in plans:
        configure(plan, config, True)
        configure(plan, config, False)
    custom = resolve(dict(INPUT_MGLRU="Enable", INPUT_LTO="Thin", INPUT_TCP_BBR="Enable",
                          INPUT_DEBUG_CHECKS="Reduce", INPUT_OPTIMIZATION="O3"))
    configure(custom, config, True)
    applied = config.read_text()
    assert applied.startswith(original.split("CONFIG_LRU_GEN=")[0])
    assert applied.count("CONFIG_LRU_GEN_ENABLED") == 1 and "CONFIG_LRU_GEN_ENABLED=y" in applied
    assert "CONFIG_LTO_CLANG_THIN=y" in applied and "CONFIG_LTO_CLANG_FULL=y" not in applied
    assert "CONFIG_DEBUG_PREEMPT=y" not in applied and "CONFIG_DEFAULT_CUBIC=y" not in applied
    assert "CONFIG_DEFAULT_BBR=y" in applied and "CONFIG_NET_SCH_FQ=y" in applied
    configure(custom, config, True)
    assert applied == config.read_text()
    config.write_text(applied + 'CONFIG_DEFAULT_TCP_CONG="bbr"\n')
    configure(custom, config, False)
    config.write_text(applied.replace("CONFIG_LRU_GEN_ENABLED=y", "") + 'CONFIG_DEFAULT_TCP_CONG="bbr"\n')
    try:
        configure(custom, config, False)
        raise AssertionError("missing MGLRU default accepted")
    except ValueError as error:
        assert "CONFIG_LRU_GEN_ENABLED" in str(error)

    # Replace absolute paths only in the test copy, never in the packaged helper.
    manual = resolve(dict(INPUT_CPU_UCLAMP="5", INPUT_SWAPPINESS="100", INPUT_ZRAM="lz4",
                          INPUT_IO_SCHEDULER="mq-deadline"))
    helper = root / "performance.sh"
    subprocess.run(["python3", scripts / "kernel_tuning.py", "package", config, root],
                   env=dict(os.environ, PERFORMANCE_PLAN=json.dumps(manual)), check=True)
    assert helper.read_bytes() == runtime_script(manual)
    code = helper.read_text().replace("$(id -u)", "0")
    code = re.sub(r"(?<!\w)/(?:sys|dev(?!/null)|proc)\b", lambda m: str(root) + m[0], code)
    helper.write_text(code)

    def node(name, text):
        path = root / name
        path.parent.mkdir(exist_ok=True, parents=True)
        path.write_text(text + "\n")
        return path

    clamp = node("dev/cpuctl/top-app/cpu.uclamp.min", "0.00")
    swap = node("proc/sys/vm/swappiness", "160")
    node("proc/swaps", "zram /zram0")
    size = node("sys/block/zram0/disksize", "4096")
    algo = node("sys/block/zram0/comp_algorithm", "lz4 [zstd]")
    node("dev/block/by-name/userdata", "")
    node("sys/class/block/userdata/partition", "4")
    scheduler = node("sys/class/block/queue/scheduler", "[none] mq-deadline")
    def run(*args):
        return subprocess.run(["sh", helper, *args], text=True, capture_output=True)

    assert "Active swap" in run().stderr
    assert run("invalid").returncode == 2
    assert clamp.read_text().strip() == "0.00" and swap.read_text().strip() == "160"
    assert run("apply").returncode == 1 and algo.read_text().strip() == "lz4 [zstd]"
    assert scheduler.read_text().strip() == "mq-deadline"
    assert clamp.read_text().strip() == "5" and swap.read_text().strip() == "100"
    size.write_text("0\n")
    assert run("apply").returncode == 0 and algo.read_text().strip() == "lz4"
    scheduler.write_text("[none]\n")
    assert run("apply").returncode == 1 and scheduler.read_text() == "[none]\n"
print("PASS: kernel tuning menus, overrides, config verification and optional runtime settings")
