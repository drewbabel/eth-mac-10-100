import argparse
import subprocess
import sys
import xml.etree.ElementTree as ElementTree
from pathlib import Path

from cocotb.runner import get_runner

HERE = Path(__file__).resolve().parent
ROOT = HERE.parent.parent
TESTS = ("cocotbext_sizes", "liteeth_sizes", "cocotbext_drops", "cocotbext_short_gaps")

parser = argparse.ArgumentParser()
parser.add_argument("--speed", type=int, choices=(10, 100), default=100)
parser.add_argument("--seed", type=int, default=1)
parser.add_argument("--shard", default="0/16")
parser.add_argument("--hclk-half", type=int, default=7)
parser.add_argument("--rtl", type=Path, default=ROOT / "rtl")
parser.add_argument("--build", type=Path, default=ROOT / "build" / "peer")
parser.add_argument("tests", nargs="*", default=TESTS)
args = parser.parse_args()

build = args.build.resolve()
build.mkdir(parents=True, exist_ok=True)
generated = build / "liteeth_generated.v"
peer = build / "liteeth_mac.v"
subprocess.run([sys.executable, HERE / "liteeth_mac.py", generated], cwd=build, check=True)

# Generated blocks never settle
flatten = f"read_verilog {generated}; proc; opt_clean; memory_collect; write_verilog -noattr {peer}"
subprocess.run(["yosys", "-q", "-p", flatten], cwd=build, check=True)

runner = get_runner("icarus")
runner.build(verilog_sources=[*sorted(args.rtl.resolve().glob("*.sv")), HERE / "peer_top.sv", peer],
             hdl_toplevel="peer_top", build_args=["-g2012"], build_dir=build, always=True,
             timescale=("1ns", "1ps"))
names = [f"test_{name}" for name in args.tests]
results = runner.test(
    hdl_toplevel="peer_top", test_module="test_peer", testcase=names, build_dir=build,
    test_dir=build, plusargs=[f"+hclk_half={args.hclk_half}"],
    extra_env={"SPEED": str(args.speed), "SEED": str(args.seed), "SHARD": args.shard,
               "PYTHONPATH": str(HERE)})
cases = ElementTree.parse(results).findall(".//testcase")
passed = [case.get("name") for case in cases if len(case) == 0]
if sorted(passed) != sorted(names):
    sys.exit(f"FAIL: {len(passed)} of {len(names)} tests passed")
print(f"PASS: {len(passed)} peer tests at {args.speed} Mbit/s")
