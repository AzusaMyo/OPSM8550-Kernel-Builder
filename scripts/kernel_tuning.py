#!/usr/bin/env python3
"""Resolve a single allowlisted tuning plan for CI, local builds and release verification."""
import hashlib
import json
import os
from pathlib import Path
import re
import sys

SCRIPTS = Path(__file__).resolve().parent
MENU = json.loads((SCRIPTS / "config/performance.json").read_text())


def resolve(env):
    profile = env.get("INPUT_PERFORMANCE_PROFILE", "Stock")
    if profile not in MENU["profiles"]:
        raise ValueError("unknown performance_profile")
    defaults = MENU["profiles"][profile]
    plan = {"profile": profile, "kernel": {}, "runtime": {}}
    for group in ("kernel", "runtime"):
        for key, choices in MENU[group].items():
            value = env.get("INPUT_" + key.upper(), "Preset")
            if value == "Preset":
                value = defaults.get(key, "Stock")
            if value == "Stock":
                continue
            if value not in choices:
                raise ValueError(f"invalid {key} selection")
            plan[group][key] = value
    tag = ""
    if profile != "Stock" or plan["kernel"] or plan["runtime"]:
        digest = hashlib.sha256(json.dumps(plan, sort_keys=True).encode()).hexdigest()[:10]
        name = "Custom" if profile == "Stock" else profile.split()[-1]
        tag = f"{name}-{digest}"
    return dict(plan, tag=tag)


def settings(kernel):
    result = {}
    if "mglru" in kernel:
        result.update(LRU_GEN="y", LRU_GEN_ENABLED="y" if kernel["mglru"] == "Enable" else "n")
    if "rcu_lazy" in kernel:
        result.update(RCU_LAZY="y", RCU_LAZY_DEFAULT_OFF="n" if kernel["rcu_lazy"] == "Enable" else "y")
    if "debug_checks" in kernel:
        result.update(DEBUG_PREEMPT="n", DEBUG_ATOMIC_SLEEP="n")
    if "lto" in kernel:
        result.update(LTO_NONE="n", LTO_CLANG_FULL="n", LTO_CLANG_THIN="n")
        result["LTO_CLANG_" + kernel["lto"].upper()] = "y"
    if "tcp_bbr" in kernel:
        for algo in "BIC CUBIC HTCP HYBLA VEGAS VENO WESTWOOD DCTCP CDG RENO".split():
            result["DEFAULT_" + algo] = "n"
        result.update(TCP_CONG_ADVANCED="y", TCP_CONG_BBR="y", NET_SCH_FQ="y", DEFAULT_BBR="y")
    return {"CONFIG_" + k: v for k, v in result.items()}


def configure(plan, path, write):
    expected = settings(plan["kernel"])
    if not expected:
        return
    text = path.read_text()
    if write:
        # Replace choice members together so an older selection cannot win.
        lines = [line for line in text.splitlines()
                 if line.removeprefix("# ").split("=", 1)[0].split(" ", 1)[0] not in expected]
        lines.extend(f"{k}=y" if value == "y" else f"# {k} is not set" for k, value in expected.items())
        path.write_text("\n".join(lines) + "\n")
        return
    actual = dict(re.findall(r"^(CONFIG_\w+)=(.*)$", text, re.M))
    if "tcp_bbr" in plan["kernel"]:
        expected["CONFIG_DEFAULT_TCP_CONG"] = '"bbr"'
    failed = [f"{key}={value}" for key, value in expected.items() if actual.get(key, "n") != value]
    if failed:
        raise ValueError("olddefconfig rejected " + ", ".join(failed) +
                         ". Check branch support and dependencies or select Stock for that option.")


def runtime_script(plan):
    if not plan["runtime"]:
        return b""
    script = (SCRIPTS / "templates/performance.sh").read_text()
    for key, choices in MENU["runtime"].items():
        value = plan["runtime"].get(key, "")
        if value and value not in choices:
            raise ValueError(f"invalid runtime option {key}")
        script = script.replace("@" + key + "@", value)
    return script.encode()


def main(command, *args):
    if command == "plan":
        print(json.dumps(resolve(os.environ), separators=(",", ":")))
        return
    plan = json.loads(os.environ["PERFORMANCE_PLAN"]) if "PERFORMANCE_PLAN" in os.environ else resolve({})
    if command in ("apply", "verify"):
        configure(plan, Path(args[0]), command == "apply")
    elif command == "package":
        configure(plan, Path(args[0]), False)
        script = runtime_script(plan)
        output = Path(args[1]) / "performance.sh"
        if script:
            output.write_bytes(script)
        else:
            output.unlink(missing_ok=True)
        print(json.dumps(plan, separators=(",", ":")))
    elif command == "summary":
        print("### Kernel tuning\n")
        print(f"- Preset **{plan['profile']}**")
        for group, label in (("kernel", "Build settings"), ("runtime", "Optional manual settings")):
            values = ", ".join(f"`{k}={v}`" for k, v in plan[group].items())
            print(f"- {label} — {values or 'Stock'}")
        if plan["runtime"]:
            print("- To apply runtime settings, extract `performance.sh` from the ZIP and run it manually with root.")
        print()
    else:
        raise ValueError("unknown tuning command")


if __name__ == "__main__":
    try:
        main(*sys.argv[1:])
    except ValueError as error:
        sys.exit(f"::error::Kernel tuning failed. {error}")
