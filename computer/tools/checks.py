"""Выполнение сценариев M1 в LuaJIT."""

import argparse
import os
from pathlib import Path
import shutil
import subprocess
import sys

import firmware
from paths import BUILD, ROOT
from disk import pack
from vectors import fixtures

DEMO = ROOT / "computer/tests/fixtures/boot.d2"
SUITES = "devices,hardware,drives,peripherals,processes,graphics,raster,fixed,panels,lan,hibernate,boot"


def tests(args):
    suites = set(args.suites.split(","))
    BUILD.mkdir(exist_ok=True)
    env = dict(os.environ, D2_SUITES=args.suites, D2_ROUND=str(args.seed),
               D2_SCENE=getattr(args, "scene", "boot"), D2_FIRMWARE=str(args.firmware or DEMO))
    env.update(getattr(args, "settings", {}))
    for arg, key in [("resource", "D2_RESOURCE_FILE"), ("compare_firmware", "D2_COMPARE_FILE")]:
        if path := getattr(args, arg, None):
            env[key] = str(path.resolve())
    if suites & {"bios", "kernel", "system", "desk", "net_apps"}:
        firmware.build()
    if "bios" in suites:
        (BUILD / "system1.img").write_bytes(pack(DEMO, "hdd"))
    if "kernel" in suites:
        firmware.kernel()
    fixtures(BUILD, suites)
    exe = shutil.which(os.getenv("LUAJIT", "luajit"))
    if not exe:
        raise SystemExit("Для проверки нужен LuaJIT 2.1")
    result = subprocess.run([exe, "computer/tests/run.lua"], cwd=ROOT, env=env,
                            stdout=subprocess.PIPE, stderr=subprocess.STDOUT, timeout=args.timeout)
    (BUILD / "test.log").write_bytes(result.stdout)
    lines = result.stdout.decode("utf-8", errors="replace").splitlines()
    if result.returncode or lines.count("D2_DONE") != 1 or any(s.startswith("D2_FAIL") for s in lines):
        print("\n".join(lines[-15:]), file=sys.stderr)
        raise SystemExit("Подробности в build/test.log")
    for line in lines:
        if line.startswith(("D2_ENV", "D2_OK")):
            print(" ".join(line.split("\t")[1:]))
    return lines


def arguments():
    parser = argparse.ArgumentParser(description=__doc__)
    parser.add_argument("--suites", default=SUITES)
    parser.add_argument("--firmware", type=Path)
    parser.add_argument("--resource", type=Path)
    parser.add_argument("--compare-firmware", type=Path)
    parser.add_argument("--seed", type=int, default=1)
    parser.add_argument("--timeout", type=int, default=90)
    parser.add_argument("--scene", default="boot")
    return parser


if __name__ == "__main__":
    tests(arguments().parse_args())
